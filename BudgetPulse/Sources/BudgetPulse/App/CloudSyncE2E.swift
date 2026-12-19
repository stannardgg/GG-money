import Foundation
import CoreData

/// 云端同步端到端诊断（`BudgetPulse --cloudsync-e2e <email> <verificationId> <isExisting 0|1> <code>`）：
/// 使用纯内存 Core Data 账本与临时目录中的基线文件，真实登录云端账号并验证双向同步全流程，
/// 不读写用户的真实账本数据。
@MainActor
enum CloudSyncE2E {
    private static var passed = 0
    private static var failed = 0
    private static var failures: [String] = []

    static func run(arguments: [String]) async -> Int32 {
        setvbuf(stdout, nil, _IONBF, 0)
        passed = 0
        failed = 0
        failures = []
        do {
            return try await execute(arguments: arguments)
        } catch {
            fail("端到端诊断异常：\((error as? CloudAPIError)?.message ?? error.localizedDescription)")
            return finish()
        }
    }

    private struct Fixture {
        var foodId = "11111111-1111-4111-8111-111111111111"
        var transportId = "22222222-2222-4222-8222-222222222222"
        var petId = "33333333-3333-4333-8333-333333333333"
        var coffeeId = "aaaaaaa1-aaaa-4aaa-8aaa-aaaaaaaaaaa1"
        var catFoodId = "aaaaaaa2-aaaa-4aaa-8aaa-aaaaaaaaaaa2"
        var taxiId = "aaaaaaa3-aaaa-4aaa-8aaa-aaaaaaaaaaa3"
        var studyId = "cccccccc-0000-4000-8000-000000000001"
        var monthKey = ""

        static func load() -> Fixture {
            var fixture = Fixture()
            if let raw = ProcessInfo.processInfo.environment["BP_E2E_FIXTURE"],
               let data = raw.data(using: .utf8),
               let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
                if let value = dict["foodId"] { fixture.foodId = value.lowercased() }
                if let value = dict["transportId"] { fixture.transportId = value.lowercased() }
                if let value = dict["petId"] { fixture.petId = value.lowercased() }
                if let value = dict["coffeeId"] { fixture.coffeeId = value.lowercased() }
                if let value = dict["catFoodId"] { fixture.catFoodId = value.lowercased() }
                if let value = dict["taxiId"] { fixture.taxiId = value.lowercased() }
                if let value = dict["studyId"] { fixture.studyId = value.lowercased() }
                if let value = dict["monthKey"] { fixture.monthKey = value }
            }
            return fixture
        }
    }

    private static func execute(arguments: [String]) async throws -> Int32 {

        let rest = Array(arguments.drop(while: { $0 != "--cloudsync-e2e" }).dropFirst())
        guard rest.count >= 4 else {
            print("用法：--cloudsync-e2e <email> <verificationId> <isExisting 0|1> <code>")
            return 2
        }
        let email = rest[0]
        let verificationId = rest[1]
        let isExisting = rest[2] == "1"
        let code = rest[3]
        let fixture = Fixture.load()
        let account = "cloud.session.e2e"

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bp-sync-e2e-\(Int(Date().timeIntervalSince1970))", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        setenv("BP_APPSUPPORT_DIR", tmpDir.path, 1)
        defer {
            KeychainHelper.delete(account: account)
            try? FileManager.default.removeItem(at: tmpDir)
        }

        // 模拟“本地已有账本”的初始状态：默认分类 + 近 6 个月示例数据
        let container = ModelContainerFactory.makeInMemoryContainer()
        let repo = LedgerRepository(container: container)
        repo.bootstrap()
        let initialLocalCount = repo.allExpenses().count
        print("初始本地账本：\(initialLocalCount) 笔账单、\(repo.activeCategories().count) 个分类")

        let api = CloudAPI()
        let stateURL = tmpDir.appendingPathComponent("cloud-sync-state.json")
        let service = CloudSyncService(repo: repo, api: api, stateURL: stateURL, sessionAccount: account, pollingEnabled: false, observeLocalChanges: false)
        var appliedCount = 0
        service.onRemoteApplied = { appliedCount += 1 }

        // ---------- 1. 邮箱验证码登录 + 首次同步（云端已有账本 → 以云端为准） ----------
        do {
            try await service.completeVerificationForDiagnostics(email: email, verificationId: verificationId, isExistingUser: isExisting, code: code)
        } catch {
            fail("验证码登录失败：\((error as? CloudAPIError)?.message ?? error.localizedDescription)")
            return finish()
        }
        check(service.isSignedIn, "邮箱验证码验证通过并建立云端会话")
        check(service.accountEmail?.lowercased() == email.lowercased(), "登录账号为 \(service.accountEmail ?? "nil")")
        check(service.phase == .idle, "登录后首次同步完成（phase=\(service.phase)）")
        check(appliedCount > 0, "首次同步把云端账本写入了本地（回调 \(appliedCount) 次）")
        guard let token = service.accessTokenForDiagnostics() else {
            fail("未能获取访问令牌")
            return finish()
        }

        var cloud = try await api.fetchAll(token: token)
        var local = repo.projectCloudSnapshot()
        check(local.sameContent(as: cloud), "首次同步后本地账本与云端完全一致（分类 \(cloud.categories.count) / 账单 \(cloud.expenses.count) / 预算 \(cloud.budgets.count)）")
        check(repo.allExpenses().count == 2, "云端 2 笔账单覆盖本地原有 \(initialLocalCount) 笔示例账单（实际 \(repo.allExpenses().count) 笔）")
        check(repo.allExpenses().contains(where: { $0.note == "Web 咖啡" && $0.amount == Decimal(string: "32.50") && $0.category?.name == "餐饮零食" }), "本地出现 Web 端账单「Web 咖啡」¥32.50（餐饮零食）")
        check(repo.allExpenses().contains(where: { $0.note == "猫粮" && $0.category?.name == "宠物" && $0.countsTowardBudget == false && $0.amount == Decimal(128) }), "本地出现 Web 端账单「猫粮」¥128（宠物、不计入预算）")
        check(repo.activeCategories().first(where: { $0.name == "宠物" })?.symbolName == "heart.fill", "Web 端分类「宠物」图标 health → 本地 heart.fill")
        check(repo.activeCategories().first(where: { $0.name == "餐饮零食" })?.uuid.uuidString.lowercased() == fixture.foodId, "本地默认分类重绑定为云端同名分类 ID（无重复分类）")

        let monthKey = fixture.monthKey.isEmpty ? DateHelpers.monthKey(for: Date()) : fixture.monthKey
        if let localBudget = repo.canonicalBudgets().first(where: { $0.monthKey == monthKey }) {
            check(LedgerRepository.cents(from: localBudget.totalLimit) == 480000, "本月预算已同步为 ¥4,800（实际 \(localBudget.totalLimit)）")
            check(localBudget.categoryLimits[fixture.foodId] == 150000 && localBudget.categoryLimits[fixture.petId] == 50000, "云端分类子预算已完整保存在本地预算记录中")
            check(cloud.budgets[monthKey]?.totalLimitCents == 480000, "云端本月（\(monthKey)）预算为 480000 分")
        } else {
            fail("本地缺少本月（\(monthKey)）预算记录")
        }

        let backupFiles = ((try? FileManager.default.contentsOfDirectory(at: tmpDir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("同步前本地备份-") }
        check(backupFiles.count == 1, "覆盖本地前已自动导出原账本 JSON 备份（\(backupFiles.map(\.lastPathComponent))）")
        check(service.lastMessage?.contains("已采用云端账本") == true, "首次同步提示：\(service.lastMessage ?? "nil")")
        check(FileManager.default.fileExists(atPath: stateURL.path), "同步基线文件已写入磁盘")

        // ---------- 2. 本地新增账单 → 自动上传云端 ----------
        guard let food = repo.activeCategories().first(where: { $0.name == "餐饮零食" }) else {
            fail("找不到餐饮零食分类")
            return finish()
        }
        let revBeforePush = try await api.revStamp(token: token)
        repo.addExpense(amount: Decimal(string: "45.5") ?? 45.5, category: food, occurredAt: Date(), note: "本地新增午餐", tags: ["本地"], countsTowardBudget: true)
        await service.syncNow()
        cloud = try await api.fetchAll(token: token)
        local = repo.projectCloudSnapshot()
        check(cloud.expenses.count == 3, "本地新增账单后云端共 3 笔（实际 \(cloud.expenses.count)）")
        if let lunch = cloud.expenses.values.first(where: { $0.note == "本地新增午餐" }) {
            check(lunch.amountCents == 4550, "云端账单金额 4550 分（¥45.50），实际 \(lunch.amountCents)")
            check(lunch.tags == ["本地"], "云端账单标签同步为 [本地]")
            check(lunch.categoryId == food.uuid.uuidString.lowercased(), "云端账单关联本地选择的分类 ID")
        } else {
            fail("云端未找到本地新增的账单「本地新增午餐」")
        }
        check(try await api.revStamp(token: token) != revBeforePush, "本地写入后云端修订号递增")
        check(local.sameContent(as: cloud), "本地新增推送后本地与云端一致")
        check(service.phase == .idle, "本地写入同步完成（phase=\(service.phase)）")

        // ---------- 3. 本地修改总预算 → 上传时保留 Web 端分类子预算 ----------
        repo.setTotalLimit(5000, monthKey: monthKey)
        await service.syncNow()
        cloud = try await api.fetchAll(token: token)
        if let remoteBudget = cloud.budgets[monthKey] {
            check(remoteBudget.totalLimitCents == 500000, "本地总预算 ¥5,000 已上传云端（实际 \(remoteBudget.totalLimitCents) 分）")
            check(remoteBudget.categoryLimits[fixture.foodId] == 150000 && remoteBudget.categoryLimits[fixture.petId] == 50000, "上传预算时完整保留 Web 端分类子预算")
        } else {
            fail("云端缺少本月预算")
        }

        // ---------- 4. 模拟 Web 端修改（改账单 / 删账单 / 新增账单 / 改分类）→ 拉取到本地 ----------
        let now = Date()
        let foodId = fixture.foodId
        let transportId = fixture.transportId
        let petId = fixture.petId
        let coffeeOccurred = CloudDate.parse("2026-12-16T10:15:30.123+08:00") ?? now
        try await api.upsertExpenses([
            CloudExpense(id: fixture.coffeeId, amountCents: 3900, categoryId: foodId, occurredAt: coffeeOccurred, note: "Web 咖啡(改)", tags: ["日常", "测试"], countsTowardBudget: true, createdAt: coffeeOccurred, updatedAt: now)
        ], token: token)
        try await api.deleteExpense(id: fixture.catFoodId, token: token)
        try await api.upsertExpenses([
            CloudExpense(id: fixture.taxiId, amountCents: 5200, categoryId: transportId, occurredAt: now, note: "手机新增打车", tags: ["出行"], countsTowardBudget: true, createdAt: now, updatedAt: now)
        ], token: token)
        try await api.upsertCategories([
            CloudCategory(id: petId, name: "宠物", icon: "gift", colorHex: "#FF375F", sortOrder: 2, isArchived: false, updatedAt: now)
        ], token: token)

        await service.syncNow()
        check(service.phase == .idle, "拉取云端变更后同步完成（phase=\(service.phase)）")
        let localExpenses = repo.allExpenses()
        check(localExpenses.count == 3, "云端变更拉取后本地共 3 笔账单（实际 \(localExpenses.count)）")
        check(localExpenses.contains(where: { $0.note == "Web 咖啡(改)" && $0.amount == Decimal(39) }), "Web 端修改的账单「Web 咖啡(改)」¥39 已同步到本地")
        check(!localExpenses.contains(where: { $0.note == "猫粮" }), "Web 端删除的账单「猫粮」已从本地移除")
        check(localExpenses.contains(where: { $0.note == "手机新增打车" && $0.amount == Decimal(52) && $0.category?.name == "交通出行" }), "Web 端新增账单「手机新增打车」¥52 已同步到本地（交通出行）")
        check(localExpenses.contains(where: { $0.note == "本地新增午餐" }), "本地新增的账单在云端变更拉取后仍保留")
        if let pet = repo.activeCategories().first(where: { $0.name == "宠物" }) {
            check(pet.symbolName == "gift.fill" && pet.colorHex.uppercased() == "#FF375F", "Web 端修改分类「宠物」为 gift/#FF375F 已同步到本地（实际 \(pet.symbolName) \(pet.colorHex)）")
        } else {
            fail("本地找不到宠物分类")
        }
        if let localBudget = repo.canonicalBudgets().first(where: { $0.monthKey == monthKey }) {
            check(LedgerRepository.cents(from: localBudget.totalLimit) == 500000, "云端变更拉取后本地总预算仍为 ¥5,000")
        }
        local = repo.projectCloudSnapshot()
        cloud = try await api.fetchAll(token: token)
        check(local.sameContent(as: cloud), "拉取云端变更后本地与云端一致")

        // ---------- 5. 本地删除账单 / 新增分类与账单 → 上传云端 ----------
        if let lunchLocal = repo.allExpenses().first(where: { $0.note == "本地新增午餐" }) {
            repo.deleteExpense(lunchLocal)
        }
        guard let travel = repo.addCategory(name: "旅行基金", symbolName: "airplane", colorHex: "#64D2FF") else {
            fail("本地新增分类失败")
            return finish()
        }
        repo.addExpense(amount: Decimal(88), category: travel, occurredAt: Date(), note: "旅行存款", tags: [], countsTowardBudget: false)
        await service.syncNow()
        cloud = try await api.fetchAll(token: token)
        check(!cloud.expenses.values.contains(where: { $0.note == "本地新增午餐" }), "本地删除的账单已从云端移除")
        if let remoteTravel = cloud.categories.values.first(where: { $0.name == "旅行基金" }) {
            check(remoteTravel.icon == "travel" && remoteTravel.colorHex.uppercased() == "#64D2FF", "本地新增分类「旅行基金」已上传（airplane → travel）")
            if let travelExpense = cloud.expenses.values.first(where: { $0.note == "旅行存款" }) {
                check(travelExpense.amountCents == 8800 && travelExpense.categoryId == remoteTravel.id && travelExpense.countsTowardBudget == false, "本地新增账单「旅行存款」¥88 已上传并关联新分类")
            } else {
                fail("云端未找到账单「旅行存款」")
            }
        } else {
            fail("云端未找到分类「旅行基金」")
        }
        local = repo.projectCloudSnapshot()
        check(local.sameContent(as: cloud), "删除与新增推送后本地与云端一致")

        // ---------- 6. 本地与云端并发创建同名分类 → 自动重绑定，不产生重复 ----------
        let studyId = fixture.studyId
        let cloudCreatedAt = Date()
        try await api.upsertCategories([
            CloudCategory(id: studyId, name: "学习", icon: "book", colorHex: "#5E5CE6", sortOrder: 5, isArchived: false, updatedAt: cloudCreatedAt)
        ], token: token)
        try? await Task.sleep(nanoseconds: 40_000_000)
        repo.addCategory(name: "学习", symbolName: "book.fill", colorHex: "#0A84FF")
        await service.syncNow()
        check(service.phase == .idle, "同名分类冲突处理完成（phase=\(service.phase)）")
        cloud = try await api.fetchAll(token: token)
        let remoteStudy = cloud.categories.values.filter { $0.name == "学习" }
        check(remoteStudy.count == 1 && remoteStudy.first?.id == studyId, "云端「学习」分类仅一条且保持云端 ID（实际 \(remoteStudy.map { "\($0.id):\($0.colorHex)" })）")
        let localStudy = repo.activeCategories().filter { $0.name == "学习" }
        check(localStudy.count == 1 && localStudy.first?.uuid.uuidString.lowercased() == studyId, "本地「学习」分类已重绑定为云端 ID（实际 \(localStudy.map { $0.uuid.uuidString })）")
        local = repo.projectCloudSnapshot()
        check(local.sameContent(as: cloud), "同名分类冲突处理后本地与云端一致")

        // ---------- 7. 会话与基线持久化：重建服务实例后恢复登录且同步为空转 ----------
        let revBeforeRestore = try await api.revStamp(token: token)
        let service2 = CloudSyncService(repo: repo, api: api, stateURL: stateURL, sessionAccount: account, pollingEnabled: false, observeLocalChanges: false)
        service2.start()
        for _ in 0..<150 {
            if !service2.isSyncing, service2.lastSyncedAt != nil { break }
            try? await Task.sleep(nanoseconds: 30_000_000)
        }
        check(service2.isSignedIn, "重建实例后从本地安全存储恢复登录状态")
        check(service2.accountEmail?.lowercased() == email.lowercased(), "恢复的账号邮箱正确：\(service2.accountEmail ?? "nil")")
        check(service2.phase == .idle, "恢复会话后同步无错误（phase=\(service2.phase)）")
        check(try await api.revStamp(token: token) == revBeforeRestore, "恢复会话后的同步为无变更空转（云端修订号未变）")

        // ---------- 8. 退出登录：清除凭据，保留本地账本 ----------
        let countBeforeSignOut = repo.allExpenses().count
        await service.signOut()
        check(!service.isSignedIn && service.phase == .signedOut, "退出登录后回到未登录状态")
        check(KeychainHelper.read(account: account) == nil, "退出登录清除本地会话凭据")
        check(repo.allExpenses().count == countBeforeSignOut, "退出登录后本地账本完整保留（Local-First）")

        return finish()
    }

    private static func check(_ condition: Bool, _ message: String) {
        if condition {
            passed += 1
            print("PASS \(message)")
        } else {
            fail(message)
        }
    }

    private static func fail(_ message: String) {
        failed += 1
        failures.append(message)
        print("FAIL \(message)")
    }

    private static func finish() -> Int32 {
        print("\n===== BudgetPulse 云同步端到端结果 =====")
        print("通过 \(passed) 项，失败 \(failed) 项")
        for item in failures { print("  FAIL \(item)") }
        return failed == 0 ? 0 : 1
    }
}
