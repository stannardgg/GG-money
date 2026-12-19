import Foundation
import AppKit
import Observation

/// 账号云同步服务：使用与 Web 端相同的邮箱验证码账号登录 WorkBuddy 云服务，
/// 本地 Core Data 账本与云端 PostgreSQL 账本做三方合并式双向同步。
///
/// 同步策略：
/// - 首次同步（该账号尚无本地基线）：云端已有账单/预算时以云端为准覆盖本地（覆盖前自动导出本地 JSON 备份）；
///   云端为空时把本地账本上传到云端；
/// - 之后每 3 秒轮询云端修订号，本地账本有修改时立即（防抖 0.35s）推送；
///   云端修订号变化时拉取全量账本，与「上次基线 / 本地 / 云端」做三方合并，冲突按 updatedAt 较新者胜出、修改优先于删除。
@MainActor
@Observable
final class CloudSyncService {
    enum Phase: Equatable {
        case signedOut
        case idle
        case syncing
        case error(String)
    }

    /// 内部：推送分类遇到重名冲突并已重绑定分类 ID，需要立即重跑一轮同步
    private struct SyncRestartNeeded: Error {}

    // MARK: - 可观察状态（供界面绑定）

    private(set) var phase: Phase = .signedOut
    private(set) var accountEmail: String?
    private(set) var lastSyncedAt: Date?
    private(set) var lastMessage: String?
    private(set) var authNotice: String?
    private(set) var pendingVerificationEmail: String?
    private(set) var pendingIsExistingUser = false
    private(set) var isAuthBusy = false
    private(set) var isSyncing = false

    /// 云端变更写入本地后回调（用于通知界面刷新数据版本）
    var onRemoteApplied: (() -> Void)?

    var isSignedIn: Bool { session != nil }

    // MARK: - 依赖

    private let repo: LedgerRepository
    private let api: CloudAPI
    private let stateURL: URL
    private let sessionAccount: String
    private let pollingEnabled: Bool

    // MARK: - 内部状态

    private var session: CloudSession?
    private var pendingVerificationId: String?
    private var state: CloudSyncState?
    private var pendingRequested = false
    private var debounceTask: Task<Void, Never>?
    private var timer: Timer?
    private var activationObserver: NSObjectProtocol?

    init(
        repo: LedgerRepository,
        api: CloudAPI = CloudAPI(),
        stateURL: URL = AppSupportPaths.cloudSyncStateURL,
        sessionAccount: String = "cloud.session",
        pollingEnabled: Bool = true,
        observeLocalChanges: Bool = true
    ) {
        self.repo = repo
        self.api = api
        self.stateURL = stateURL
        self.sessionAccount = sessionAccount
        self.pollingEnabled = pollingEnabled
        // 本地任何写入（记账 / 改预算 / 分类变更 / 导入 / 重置）后尽快触发同步推送
        if observeLocalChanges {
            repo.onChange = { [weak self] in
                self?.requestSync(delay: 0.35)
            }
        }
    }

    // MARK: - 生命周期

    func start() {
        loadStateFromDisk()
        restoreStoredSession()
        guard pollingEnabled else { return }
        let newTimer = Timer(timeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.requestSync() }
        }
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.requestSync() }
        }
    }

    private func restoreStoredSession() {
        guard let text = KeychainHelper.read(account: sessionAccount),
              let data = text.data(using: .utf8),
              let saved = try? JSONDecoder().decode(CloudSession.self, from: data) else {
            return
        }
        session = saved
        accountEmail = saved.email.isEmpty ? nil : saved.email
        phase = .idle
        startSyncIfIdle()
    }

    private func persistSession(_ value: CloudSession) {
        guard let data = try? JSONEncoder().encode(value), let text = String(data: data, encoding: .utf8) else { return }
        KeychainHelper.save(text, account: sessionAccount)
    }

    // MARK: - 登录 / 退出

    private func isValidEmail(_ email: String) -> Bool {
        email.range(of: "^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$", options: .regularExpression) != nil
    }

    /// 第一步：发送邮箱验证码（新邮箱验证通过后自动创建账号，与 Web 端一致，无需密码）。
    func sendEmailCode(_ rawEmail: String) async throws {
        let email = rawEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard isValidEmail(email) else {
            throw CloudAPIError.invalidRequest("请输入正确的邮箱地址")
        }
        guard !isAuthBusy else { return }
        isAuthBusy = true
        defer { isAuthBusy = false }
        authNotice = nil
        do {
            let result = try await api.sendOtp(email: email)
            pendingVerificationId = result.verificationId
            pendingIsExistingUser = result.isExistingUser
            pendingVerificationEmail = email
        } catch let error as CloudAPIError {
            switch error {
            case .rateLimited:
                throw CloudAPIError.rateLimited("操作过于频繁，请稍后再试")
            case .invalidRequest(let message):
                throw CloudAPIError.invalidRequest(message.contains("邮箱") || message.contains("email") ? "请输入正确的邮箱地址" : message)
            default:
                throw error
            }
        }
    }

    /// 第二步：校验验证码并建立云端会话；登录成功后立即执行一次同步。
    func verifyEmailCode(email rawEmail: String, code rawCode: String) async throws {
        let email = rawEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard pendingVerificationEmail == email, let verificationId = pendingVerificationId else {
            throw CloudAPIError.invalidRequest("请先为当前邮箱获取验证码")
        }
        guard !code.isEmpty else {
            throw CloudAPIError.invalidRequest("请输入邮件中的验证码")
        }
        guard !isAuthBusy else { return }
        isAuthBusy = true
        defer { isAuthBusy = false }
        authNotice = nil

        let verificationToken: String
        do {
            verificationToken = try await api.verifyOtpCode(verificationId: verificationId, code: code)
        } catch let error as CloudAPIError {
            if case .invalidRequest = error {
                throw CloudAPIError.invalidRequest("验证码错误或已过期，请重新获取")
            }
            throw error
        }

        let newSession: CloudSession
        do {
            if pendingIsExistingUser {
                newSession = try await api.signIn(email: email, verificationToken: verificationToken)
            } else {
                newSession = try await api.signUp(email: email, verificationToken: verificationToken)
            }
        } catch let error as CloudAPIError {
            if case .invalidRequest = error {
                throw CloudAPIError.invalidRequest("验证码错误或已过期，请重新获取")
            }
            if error.isUnauthenticated {
                throw CloudAPIError.invalidRequest("登录失败，请重新获取验证码")
            }
            throw error
        }

        var resolved = newSession
        if resolved.email.isEmpty { resolved.email = email }
        session = resolved
        persistSession(resolved)
        accountEmail = resolved.email
        pendingVerificationId = nil
        pendingVerificationEmail = nil
        pendingIsExistingUser = false
        lastMessage = nil
        authNotice = nil
        phase = .idle
        if let cached = state, cached.userId != resolved.userId { state = nil }
        // 登录后立刻同步一次（首次登录会按策略合并 / 覆盖，覆盖前自动备份）
        await performSyncLoop()
    }

    func clearPendingAuth() {
        pendingVerificationId = nil
        pendingVerificationEmail = nil
        pendingIsExistingUser = false
        authNotice = nil
    }

    // MARK: - 诊断接口（仅供 `--cloudsync-e2e` 自动化验证使用）

    /// 使用已由外部获取的 verificationId 与验证码完成验证登录。
    func completeVerificationForDiagnostics(email: String, verificationId: String, isExistingUser: Bool, code: String) async throws {
        pendingVerificationEmail = email.lowercased()
        pendingVerificationId = verificationId
        pendingIsExistingUser = isExistingUser
        try await verifyEmailCode(email: email, code: code)
    }

    func accessTokenForDiagnostics() -> String? {
        session?.accessToken
    }

    func signOut() async {
        let token = session?.accessToken
        // 先清除本地登录态，界面立即回到未登录；再尽力通知云端吊销会话（离线超时不影响退出）
        KeychainHelper.delete(account: sessionAccount)
        session = nil
        accountEmail = nil
        pendingVerificationId = nil
        pendingVerificationEmail = nil
        pendingIsExistingUser = false
        lastSyncedAt = nil
        lastMessage = nil
        authNotice = nil
        phase = .signedOut
        debounceTask?.cancel()
        if let token, !token.isEmpty {
            await api.signOut(token: token)
        }
    }

    // MARK: - 同步调度

    /// 立即同步（设置页按钮 / 登录后 / 测试）。
    func syncNow() async {
        guard session != nil else { return }
        await performSyncLoop()
    }

    /// 请求一次同步；delay > 0 时做防抖（本地高频写入时合并为一次推送）。
    func requestSync(delay: TimeInterval = 0) {
        guard session != nil else { return }
        if isSyncing {
            pendingRequested = true
            return
        }
        debounceTask?.cancel()
        if delay > 0 {
            debounceTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.startSyncIfIdle()
            }
        } else {
            startSyncIfIdle()
        }
    }

    private func startSyncIfIdle() {
        guard session != nil else { return }
        if isSyncing {
            pendingRequested = true
            return
        }
        Task { @MainActor in
            await self.performSyncLoop()
        }
    }

    private func performSyncLoop() async {
        guard session != nil else { return }
        if isSyncing {
            pendingRequested = true
            return
        }
        isSyncing = true
        defer { isSyncing = false }
        var rounds = 0
        repeat {
            pendingRequested = false
            await performSyncOnce()
            rounds += 1
            if case .error = phase { pendingRequested = false }
            if session == nil { pendingRequested = false }
        } while pendingRequested && rounds < 5
    }

    // MARK: - 单轮同步

    private func performSyncOnce() async {
        guard let current = session else {
            phase = .signedOut
            return
        }
        do {
            // 令牌临期自动续期
            var sess = current
            if sess.expiresAt.timeIntervalSinceNow < 90 {
                sess = try await api.refresh(session: sess)
                session = sess
                persistSession(sess)
                if !sess.email.isEmpty { accountEmail = sess.email }
            }
            let token = sess.accessToken
            let userId = sess.userId
            guard !userId.isEmpty else {
                throw CloudAPIError.unauthenticated("登录状态已失效，请重新登录")
            }

            // 基线必须属于当前账号；否则按首次同步处理
            if let cached = state, cached.userId != userId {
                state = nil
            }
            if state == nil { loadStateFromDisk() }
            if let loaded = state, loaded.userId != userId { state = nil }

            if let existing = state {
                try await performIncrementalSync(token: token, userId: userId, existing: existing)
            } else {
                try await performInitialSync(token: token, userId: userId)
            }
            phase = .idle
            lastSyncedAt = Date()
        } catch is CancellationError {
            phase = .idle
        } catch is SyncRestartNeeded {
            // 分类重名冲突已重绑定 ID，立即重跑一轮
            pendingRequested = true
            phase = .syncing
        } catch let error as CloudAPIError {
            handleSyncError(error)
        } catch {
            phase = .error("同步失败：\(error.localizedDescription)")
        }
    }

    private func handleSyncError(_ error: CloudAPIError) {
        if error.isUnauthenticated {
            session = nil
            accountEmail = nil
            KeychainHelper.delete(account: sessionAccount)
            pendingVerificationEmail = nil
            pendingVerificationId = nil
            phase = .signedOut
            authNotice = "登录状态已失效，请重新登录"
        } else {
            phase = .error(error.message)
        }
    }

    // MARK: - 首次同步

    private func performInitialSync(token: String, userId: String) async throws {
        phase = .syncing
        // 与 Web 端一致：先取修订号再读数据，保证读取期间的其他写入能被下一轮轮询感知
        let revBefore = (try? await api.revStamp(token: token)) ?? ""
        let cloud = try await api.fetchAll(token: token)
        // 本地分类与云端已有分类重名（如默认分类、Web 端已建同名分类）：先重绑定为云端 ID，避免唯一索引冲突
        rebindClashingCategories(cloud: cloud)
        let localSnap = repo.projectCloudSnapshot()
        let cloudHasLedgerData = !cloud.expenses.isEmpty || !cloud.budgets.isEmpty

        if cloudHasLedgerData {
            // 云端已有账本：以云端为准同步到本地；覆盖前备份本地账本
            let backupURL = repo.backupLocalLedger(reason: "initial")
            let changed = repo.applyCloudSnapshot(cloud)
            if changed { onRemoteApplied?() }
            let newState = CloudSyncState(userId: userId, lastRev: revBefore, base: cloud)
            saveStateToDisk(newState)
            state = newState
            if let backupURL {
                lastMessage = "首次同步：已采用云端账本（原本地账本已备份为「\(backupURL.lastPathComponent)」）"
            } else {
                lastMessage = "首次同步：已把云端账本同步到本地"
            }
        } else {
            // 云端尚无账单与预算：把本地账本上传到云端（云端可能已有默认分类，取并集）
            let merged = unionSnapshot(local: localSnap, cloud: cloud)
            let ops = CloudReconciler.diff(merged: merged, cloud: cloud)
            if ops.hasPushes {
                try await push(result: ops, token: token)
            }
            let changed = repo.applyCloudSnapshot(merged)
            if changed { onRemoteApplied?() }
            let rev = (try? await api.revStamp(token: token)) ?? revBefore
            let newState = CloudSyncState(userId: userId, lastRev: rev, base: merged)
            saveStateToDisk(newState)
            state = newState
            lastMessage = merged.expenses.isEmpty ? "首次同步：已连接云端账本" : "首次同步：已把本地账本上传到云端"
        }
    }

    private func unionSnapshot(local: CloudSnapshot, cloud: CloudSnapshot) -> CloudSnapshot {
        var merged = cloud
        for (key, category) in local.categories { merged.categories[key] = category }
        for (key, expense) in local.expenses {
            if let remote = cloud.expenses[key] {
                merged.expenses[key] = expense.updatedAt.timeIntervalSince(remote.updatedAt) > CloudDate.tolerance ? expense : remote
            } else {
                merged.expenses[key] = expense
            }
        }
        for (key, budget) in local.budgets {
            if let remote = cloud.budgets[key] {
                merged.budgets[key] = budget.updatedAt.timeIntervalSince(remote.updatedAt) > CloudDate.tolerance ? budget : remote
            } else {
                merged.budgets[key] = budget
            }
        }
        return merged
    }

    // MARK: - 增量同步（三方合并）

    private func performIncrementalSync(token: String, userId: String, existing: CloudSyncState) async throws {
        var st = existing
        var localSnap = repo.projectCloudSnapshot()
        let localChanged = !localSnap.sameContent(as: st.base)
        let rev = try await api.revStamp(token: token)
        let cloudChanged = rev != st.lastRev
        if !localChanged && !cloudChanged {
            return
        }
        phase = .syncing
        let cloud = try await api.fetchAll(token: token)
        rebindClashingCategories(cloud: cloud)
        localSnap = repo.projectCloudSnapshot()

        let result = CloudReconciler.merge(base: st.base, local: localSnap, cloud: cloud)
        // 先把合并结果应用到本地（包含云端新增/修改/删除与本地胜出的修改）
        let localApplied = repo.applyCloudSnapshot(result.merged)
        if localApplied { onRemoteApplied?() }
        // 再把本地相对云端的差量写回云端
        var pushed = false
        if result.hasPushes {
            try await push(result: result, token: token)
            pushed = true
        }
        let newRev: String
        if pushed {
            newRev = (try? await api.revStamp(token: token)) ?? ""
        } else {
            newRev = rev
        }
        st.userId = userId
        st.base = result.merged
        st.lastRev = newRev
        st.savedAt = Date()
        saveStateToDisk(st)
        state = st
    }

    // MARK: - 推送云端

    private func push(result: CloudMergeResult, token: String) async throws {
        let now = Date()
        func stamp(_ date: Date) -> Date { date.timeIntervalSince1970 < 1_000_000_000 ? now : date }

        // 1. 分类：逐个上传，识别重名唯一索引冲突并重绑定为云端同名分类 ID
        for category in result.upsertCategories {
            var payload = category
            payload.updatedAt = stamp(category.updatedAt)
            do {
                try await api.upsertCategories([payload], token: token)
            } catch let error as CloudAPIError where error.isUniqueViolation {
                let cloud = try await api.fetchAll(token: token)
                if let match = cloud.categories.values.first(where: {
                    $0.name.lowercased() == category.name.lowercased() && $0.id != category.id
                }), repo.rebindCategoryUUID(from: category.id, to: match.id) {
                    throw SyncRestartNeeded()
                }
                throw error
            }
        }

        // 2. 预算
        if !result.upsertBudgets.isEmpty {
            let rows = result.upsertBudgets.map { item -> CloudBudget in
                var copy = item
                copy.updatedAt = stamp(item.updatedAt)
                return copy
            }
            try await api.upsertBudgets(rows, token: token)
        }

        // 3. 账单
        if !result.upsertExpenses.isEmpty {
            let rows = result.upsertExpenses.map { item -> CloudExpense in
                var copy = item
                copy.updatedAt = stamp(item.updatedAt)
                return copy
            }
            try await api.upsertExpenses(rows, token: token)
        }

        // 4. 删除远端已不存在的账单（先删账单，再删预算，最后删分类）
        for id in result.deleteExpenseIds {
            try await api.deleteExpense(id: id, token: token)
        }
        // 5. 删除预算
        for month in result.deleteBudgetMonths {
            try await api.deleteBudget(month: month, token: token)
        }
        // 6. 删除分类：若云端仍有账单引用（外键冲突），忽略该错误，下一轮会按云端状态恢复分类
        for id in result.deleteCategoryIds {
            do {
                try await api.deleteCategory(id: id, token: token)
            } catch let error as CloudAPIError where error.isForeignKeyViolation {
                NSLog("[BudgetPulse] 分类 \(id) 仍被云端账单引用，跳过删除")
            } catch let error as CloudAPIError where error.message.contains("23503") || error.message.lowercased().contains("foreign key") {
                NSLog("[BudgetPulse] 分类 \(id) 删除被外键约束阻止：\(error.message)")
            }
        }
    }

    // MARK: - 分类重名重绑定

    private func rebindClashingCategories(cloud: CloudSnapshot) {
        let local = repo.projectCloudSnapshot()
        for category in local.categories.values where cloud.categories[category.id] == nil {
            let name = category.name.lowercased()
            guard let match = cloud.categories.values.first(where: { $0.name.lowercased() == name }) else { continue }
            if repo.rebindCategoryUUID(from: category.id, to: match.id) {
                NSLog("[BudgetPulse] 本地分类「\(category.name)」与云端同名分类冲突，已采用云端 ID")
            }
        }
    }

    // MARK: - 基线持久化

    private func loadStateFromDisk() {
        guard let data = try? Data(contentsOf: stateURL),
              let decoded = try? JSONDecoder().decode(CloudSyncState.self, from: data),
              decoded.version == 1 else { return }
        state = decoded
    }

    private func saveStateToDisk(_ value: CloudSyncState) {
        do {
            let data = try JSONEncoder().encode(value)
            try data.write(to: stateURL, options: .atomic)
        } catch {
            NSLog("[BudgetPulse] 同步基线保存失败：\(error.localizedDescription)")
        }
    }
}
