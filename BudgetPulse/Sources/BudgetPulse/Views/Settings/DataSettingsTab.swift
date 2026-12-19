import SwiftUI
import UniformTypeIdentifiers
import AppKit
import Combine

/// 数据与扩展：CSV / JSON 导出、JSON 备份恢复、示例数据与重置、本地 MCP 服务、存储信息。
struct DataSettingsTab: View {
    @Environment(AppModel.self) private var model
    private var expenses: [Expense] { model.allExpensesSorted }
    private var budgets: [MonthlyBudget] { model.allBudgets }
    private var categories: [Category] { model.allCategoriesSorted }

    @AppStorage(AppStorageKeys.mcpEnabled) private var mcpEnabled = false
    @AppStorage(AppStorageKeys.mcpPort) private var mcpPort: Int = 8765

    @BPState private var mcpPortText = "8765"
    @BPState private var mcpInitialized = false
    @BPState private var alertInfo: TransactionAlert?
    @BPState private var flashMessage: String?

    // 账号云同步（邮箱验证码登录）
    @BPState private var syncEmail = ""
    @BPState private var syncCode = ""
    @BPState private var syncAuthError: String?
    @BPState private var syncCooldownUntil: Date?
    @BPState private var syncClock = Date()
    @BPState private var syncBusy = false

    private var sync: CloudSyncService { model.cloudSync }
    private var server: MCPServer { MCPServer.shared }

    private static let syncTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            cloudSyncCard
            exportCard
            restoreCard
            sampleCard
            mcpCard
            storageCard
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { date in
            syncClock = date
        }
        .onAppear {
            mcpPortText = String(mcpPort)
            if !mcpInitialized {
                mcpInitialized = true
                if mcpEnabled && !server.isRunning {
                    server.start(port: UInt16(clamping: mcpPort))
                }
            }
        }
        .alert(item: $alertInfo) { info in
            if let confirmTitle = info.confirmTitle {
                return Alert(
                    title: Text(info.title),
                    message: Text(info.message),
                    primaryButton: .destructive(Text(confirmTitle)) { info.onConfirm?() },
                    secondaryButton: .cancel(Text("取消"))
                )
            }
            return Alert(title: Text(info.title), message: Text(info.message), dismissButton: .default(Text("好")))
        }
    }

    // MARK: - 账号云同步（Web 端 / iPhone）

    private var cloudSyncCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            CardTitle(
                title: "账号云同步（Web 端 / iPhone）",
                subtitle: "使用与 Web 版相同的邮箱账号，本地账本与云端自动双向同步",
                symbolName: "arrow.triangle.2.circlepath",
                tint: Theme.brand
            )

            if sync.isSignedIn {
                signedInCloudContent
            } else {
                signedOutCloudContent
            }
        }
        .cardStyle()
    }

    private var cooldownRemaining: Int {
        guard let until = syncCooldownUntil else { return 0 }
        return max(0, Int(ceil(until.timeIntervalSince(syncClock))))
    }

    private var syncStatusText: String {
        switch sync.phase {
        case .signedOut:
            return sync.authNotice ?? "未登录"
        case .idle:
            if let date = sync.lastSyncedAt {
                return "已同步 · \(Self.syncTimeFormatter.string(from: date))"
            }
            return "已连接云端"
        case .syncing:
            return "正在同步…"
        case .error(let message):
            return "同步失败：\(message)"
        }
    }

    private var syncStatusColor: Color {
        switch sync.phase {
        case .idle:
            return Theme.brand
        case .syncing:
            return Theme.gold
        case .error:
            return Theme.danger
        case .signedOut:
            return .secondary
        }
    }

    @ViewBuilder
    private var signedInCloudContent: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(syncStatusColor)
                .frame(width: 8, height: 8)
            Text("已登录：\(sync.accountEmail ?? "云端账号")")
                .font(.system(size: 12.5, weight: .semibold))
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Text(syncStatusText)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(syncStatusColor)
                .lineLimit(1)
                .truncationMode(.tail)
        }

        HStack(spacing: 10) {
            Button {
                Task { await sync.syncNow() }
            } label: {
                Label(sync.isSyncing ? "正在同步…" : "立即同步", systemImage: "arrow.clockwise")
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(sync.isSyncing)

            Button {
                Task { await sync.signOut() }
            } label: {
                Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(sync.isSyncing)

            Spacer()
        }

        if let message = sync.lastMessage {
            Text(message)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.brand)
                .fixedSize(horizontal: false, vertical: true)
        }

        Text("本地记账、预算与分类修改会自动上传到云端；Web 端 / iPhone 的修改每 3 秒比对一次修订号并自动拉取。离线时照常本地记账，联网后自动合并；两侧同时修改同一记录时按修改时间较新者生效，删除与修改冲突时保留修改。")
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var signedOutCloudContent: some View {
        if let notice = sync.authNotice {
            syncErrorText(notice)
        }

        HStack(spacing: 8) {
            Text("邮箱")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("you@example.com", text: $syncEmail)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .frame(maxWidth: 260)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.subtleFill))
                .disabled(syncBusy || sync.pendingVerificationEmail != nil)

            Button {
                sendSyncCode()
            } label: {
                Label(sendCodeButtonTitle, systemImage: "envelope")
            }
            .buttonStyle(SecondaryButtonStyle(horizontalPadding: 10, verticalPadding: 5))
            .disabled(syncBusy || cooldownRemaining > 0)

            Spacer(minLength: 0)
        }

        if let pendingEmail = sync.pendingVerificationEmail {
            HStack(spacing: 8) {
                Text("验证码")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("邮件中的验证码", text: $syncCode)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, design: .monospaced))
                    .frame(width: 150)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.subtleFill))
                    .disabled(syncBusy)

                Button {
                    verifySyncCode()
                } label: {
                    Label(syncBusy ? "验证中…" : "验证并登录", systemImage: "checkmark.circle")
                }
                .buttonStyle(SecondaryButtonStyle(horizontalPadding: 10, verticalPadding: 5))
                .disabled(syncBusy || syncCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button("更换邮箱") {
                    sync.clearPendingAuth()
                    syncAuthError = nil
                    syncCode = ""
                    syncCooldownUntil = nil
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .disabled(syncBusy)

                Spacer(minLength: 0)
            }

            Text("验证码已发送至 \(pendingEmail)，新邮箱验证通过后会自动创建账号（与 Web 版一致，无需设置密码）。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        if let error = syncAuthError {
            syncErrorText(error)
        }

        Text("登录后可与 Web 版（budgetpulse.app.workbuddy.host）及 iPhone 主屏幕版同步同一份账本。首次登录时：若云端已有账单或预算，将以其为准同步到本地（覆盖前会自动把本地账本备份为 JSON 文件）；若云端为空，则把本地账本上传到云端。")
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var sendCodeButtonTitle: String {
        if syncBusy { return "发送中…" }
        if cooldownRemaining > 0 { return "重新发送（\(cooldownRemaining)s）" }
        return sync.pendingVerificationEmail == nil ? "发送验证码" : "重新获取"
    }

    private func syncErrorText(_ text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(text)
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(Theme.danger)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func syncErrorMessage(_ error: Error) -> String {
        if let apiError = error as? CloudAPIError { return apiError.message }
        return error.localizedDescription
    }

    private func sendSyncCode() {
        let email = syncEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        syncAuthError = nil
        syncBusy = true
        Task { @MainActor in
            do {
                try await sync.sendEmailCode(email)
                syncEmail = email.lowercased()
                syncCode = ""
                syncCooldownUntil = Date().addingTimeInterval(60)
            } catch {
                syncAuthError = syncErrorMessage(error)
            }
            syncBusy = false
            syncClock = Date()
        }
    }

    private func verifySyncCode() {
        let email = syncEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        syncAuthError = nil
        syncBusy = true
        Task { @MainActor in
            do {
                try await sync.verifyEmailCode(email: email, code: syncCode)
                syncCode = ""
                syncCooldownUntil = nil
            } catch {
                syncAuthError = syncErrorMessage(error)
            }
            syncBusy = false
            syncClock = Date()
        }
    }

    // MARK: - 导出

    private var exportCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            CardTitle(title: "数据导出", subtitle: "CSV（UTF-8 带 BOM）与完整 JSON 备份", symbolName: "square.and.arrow.up.fill", tint: Theme.brand)

            HStack(spacing: 10) {
                Button {
                    exportAllCSV()
                } label: {
                    Label("导出全部账单 CSV", systemImage: "tablecells")
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(expenses.isEmpty)

                Button {
                    exportJSON()
                } label: {
                    Label("导出完整备份 JSON", systemImage: "doc.badge.gearshape")
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(expenses.isEmpty && budgets.isEmpty)

                Spacer()

                Text("共 \(expenses.count) 笔账单 · \(budgets.count) 个月度预算")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Text("CSV 可直接用 Excel / Numbers 打开（日期、时间、分类、金额、备注、标签、是否计入预算）；JSON 备份包含全部账单、各月月度预算、分类名称，可在下方恢复。账单明细页也支持按当前筛选结果导出 CSV。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle()
    }

    // MARK: - 恢复

    private var restoreCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            CardTitle(title: "从备份恢复", subtitle: "导入 BudgetPulse 导出的 JSON 备份", symbolName: "arrow.down.doc.fill", tint: Theme.gold)

            Button {
                importBackup()
            } label: {
                Label("选择 JSON 备份并恢复…", systemImage: "folder.badge.plus")
            }
            .buttonStyle(SecondaryButtonStyle())

            Text("恢复会将备份中的账单与预算追加到当前账本（不会删除现有数据）；备份中不存在于当前分类体系的分类名会自动创建。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle()
    }

    // MARK: - 示例数据与重置

    private var sampleCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            CardTitle(title: "示例数据与重置", subtitle: "体验统计图表，或清空后开始记录自己的账本", symbolName: "sparkles.rectangle.stack.fill", tint: Theme.gold)

            HStack(spacing: 10) {
                Button {
                    appendSampleData()
                } label: {
                    Label("追加示例数据", systemImage: "plus.rectangle.on.folder")
                }
                .buttonStyle(SecondaryButtonStyle())

                Button {
                    confirmClearAll()
                } label: {
                    Label("清空全部账单并重置", systemImage: "trash")
                }
                .buttonStyle(SecondaryButtonStyle())

                Spacer()

                if let flashMessage {
                    Text(flashMessage)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.brand)
                }
            }

            Text("当前账本：\(expenses.count) 笔账单 · \(budgets.count) 个月度预算 · \(categories.count) 个分类。示例数据覆盖近 6 个月（含本月截至今日），用于体验燃尽图、分类占比、月度趋势与 AI 助手卡片；重置后仅保留当前月默认预算（总预算 ¥4,000）和分类。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle()
    }

    // MARK: - 本地 MCP 服务

    private var mcpCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            CardTitle(
                title: "本地 MCP 服务（通道 B）",
                subtitle: "可选 · 让 Claude Desktop、Cursor 等外部 Agent 查询账本与预算",
                symbolName: "point.3.connected.trianglepath.dotted",
                tint: Color(hex: "#5E5CE6")
            )

            Toggle(isOn: Binding(
                get: { mcpEnabled },
                set: { newValue in
                    mcpEnabled = newValue
                    applyMCP()
                }
            )) {
                Text("启用本地 MCP 端点（Streamable HTTP / JSON-RPC 2.0）")
                    .font(.system(size: 12.5, weight: .medium))
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            HStack(spacing: 8) {
                Text("监听端口")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("8765", text: $mcpPortText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, design: .monospaced))
                    .frame(width: 64)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.subtleFill))
                Button("应用") { applyMCP() }
                    .buttonStyle(SecondaryButtonStyle(horizontalPadding: 10, verticalPadding: 5))

                Spacer()

                HStack(spacing: 5) {
                    Circle()
                        .fill(server.isRunning ? Theme.brand : Color.secondary.opacity(0.5))
                        .frame(width: 7, height: 7)
                    Text(server.isRunning ? "运行中 · 已处理 \(server.requestCount) 次请求" : "未启动")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(server.isRunning ? Theme.brand : .secondary)
                }
            }

            if let error = server.lastError {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(error)
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.danger)
            }

            if server.isRunning {
                VStack(alignment: .leading, spacing: 5) {
                    Text("端点：\(server.endpoint)")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .textSelection(.enabled)
                    Text("curl -s \(server.endpoint) -H 'Content-Type: application/json' -d '{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/list\"}'")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("支持方法：initialize、tools/list、tools/call（get_budget_status / query_expenses / get_category_breakdown / compare_monthly_spending / propose_record_expense）")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.subtleFill.opacity(0.7)))
            }

            Text("仅监听 127.0.0.1 回环地址，不对外网开放；外部 Agent 调用的是与内置 AI 助手相同的本地工具集，只读查询自动执行，记账仅返回待确认草稿。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle()
    }

    // MARK: - 存储信息

    private var storageCard: some View {
        let path = model.container.persistentStoreDescriptions.first?.url?.path ?? "—"
        let syncValue: String = {
            guard model.cloudSync.isSignedIn else { return "未登录（仅本地）" }
            switch model.cloudSync.phase {
            case .error: return "云同步 · 异常"
            case .syncing: return "云同步 · 同步中"
            default: return "云同步 · 已登录"
            }
        }()
        return VStack(alignment: .leading, spacing: 10) {
            CardTitle(title: "存储信息", subtitle: "Local-First · Core Data", symbolName: "internaldrive.fill", tint: .secondary)

            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("数据文件位置")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text(path)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                Button("在访达中显示") {
                    let url = URL(fileURLWithPath: path)
                    if FileManager.default.fileExists(atPath: path) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
                .buttonStyle(SecondaryButtonStyle(horizontalPadding: 10, verticalPadding: 5))
                .disabled(path == "—")
            }

            Divider().opacity(0.6)

            HStack(spacing: 14) {
                storagePill(title: "账单", value: "\(expenses.count) 笔")
                storagePill(title: "月度预算", value: "\(budgets.count) 条")
                storagePill(title: "分类", value: "\(categories.count) 个（归档 \(categories.filter(\.isArchived).count)）")
                storagePill(title: "同步", value: syncValue)
                Spacer(minLength: 0)
            }
        }
        .cardStyle()
    }

    private func storagePill(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 导出 / 导入

    private func exportAllCSV() {
        let panel = NSSavePanel()
        panel.title = "导出全部账单 CSV"
        panel.prompt = "导出"
        panel.nameFieldStringValue = "BudgetPulse-全部账单-\(DateHelpers.dayString(Date())).csv"
        panel.allowedContentTypes = [UTType.commaSeparatedText]
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let list = model.repo.allExpenses()
                try ExportService.writeCSV(expenses: list, to: url)
                alertInfo = TransactionAlert(title: "导出成功", message: "已导出 \(list.count) 笔账单（CSV，UTF-8 带 BOM）到：\n\(url.path)")
            } catch {
                alertInfo = TransactionAlert(title: "导出失败", message: error.localizedDescription)
            }
        }
    }

    private func exportJSON() {
        let panel = NSSavePanel()
        panel.title = "导出完整备份 JSON"
        panel.prompt = "导出"
        panel.nameFieldStringValue = "BudgetPulse-备份-\(DateHelpers.dayString(Date())).json"
        panel.allowedContentTypes = [UTType.json]
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let data = try ExportService.jsonData(expenses: model.repo.allExpenses(), budgets: model.repo.allBudgets())
                try data.write(to: url, options: .atomic)
                alertInfo = TransactionAlert(title: "备份成功", message: "已导出完整备份（\(expenses.count) 笔账单、\(budgets.count) 个月度预算）到：\n\(url.path)")
            } catch {
                alertInfo = TransactionAlert(title: "备份失败", message: error.localizedDescription)
            }
        }
    }

    private func importBackup() {
        let panel = NSOpenPanel()
        panel.title = "选择 BudgetPulse JSON 备份"
        panel.prompt = "恢复"
        panel.allowedContentTypes = [UTType.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let data = try Data(contentsOf: url)
                let payload = try ExportService.parseBackup(data)
                let count = model.repo.importBackup(payload)
                model.bump()
                alertInfo = TransactionAlert(
                    title: "恢复完成",
                    message: "已从备份导入 \(count) 笔账单与 \(payload.budgets.count) 个月度预算。当前账本共 \(model.repo.allExpenses().count) 笔账单。"
                )
            } catch {
                alertInfo = TransactionAlert(title: "恢复失败", message: error.localizedDescription)
            }
        }
    }

    // MARK: - 示例数据 / 重置

    private func appendSampleData() {
        if expenses.isEmpty {
            let count = model.repo.seedSampleData(now: model.now)
            model.bump()
            flashMessage = "已载入 \(count) 笔示例账单"
            return
        }
        alertInfo = TransactionAlert(
            title: "追加示例数据？",
            message: "将向当前账本追加约 160 笔示例账单，并为缺失的最近月份补充示例预算模板（不会删除或修改现有账单）。",
            confirmTitle: "追加",
            onConfirm: {
                let count = model.repo.seedSampleData(now: Date())
                model.bump()
                flashMessage = "已追加 \(count) 笔示例账单"
            }
        )
    }

    private func confirmClearAll() {
        alertInfo = TransactionAlert(
            title: "清空全部账单并重置？",
            message: "将删除全部 \(expenses.count) 笔账单与历史月份预算，仅保留当前月默认预算（总预算 ¥4,000）及现有分类。此操作不可恢复。",
            confirmTitle: "清空并重置",
            onConfirm: {
                model.repo.clearAllData(now: Date())
                model.bump()
                flashMessage = "已清空全部账单，恢复为初始预算模板"
            }
        )
    }

    // MARK: - MCP 控制

    private func applyMCP() {
        let trimmed = mcpPortText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let port = UInt16(trimmed), port >= 1024 else {
            alertInfo = TransactionAlert(title: "端口号无效", message: "请输入 1024–65535 之间的端口号，例如 8765。")
            mcpPortText = String(mcpPort)
            return
        }
        if mcpEnabled {
            server.start(port: port)
            if server.lastError == nil {
                mcpPort = Int(port)
                mcpPortText = String(port)
            }
        } else {
            server.stop()
        }
    }
}
