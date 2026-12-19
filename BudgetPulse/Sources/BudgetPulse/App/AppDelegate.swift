import AppKit
import CoreData

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        // 诊断自检模式：在内存数据库中验证核心流程后退出（不影响用户数据）
        if CommandLine.arguments.contains("--selftest") {
            Task { @MainActor in
                let code = await SelfTest.run()
                exit(code)
            }
            return
        }
        // 界面冒烟测试：离屏挂载各主要视图后退出
        if CommandLine.arguments.contains("--uiprobe") {
            Task { @MainActor in
                let code = UIProbe.run()
                exit(code)
            }
            return
        }
        // 云同步端到端诊断：以临时内存账本真实登录云端账号并验证双向同步后退出
        if CommandLine.arguments.contains("--cloudsync-e2e") {
            Task { @MainActor in
                let code = await CloudSyncE2E.run(arguments: CommandLine.arguments)
                exit(code)
            }
            return
        }
        // 存储检查：打开持久化存储（可配合 BP_STORE_URL 指向数据库副本验证模型迁移）后统计记录数并退出
        if CommandLine.arguments.contains("--storecheck") {
            Task { @MainActor in
                let container = ModelContainerFactory.makeContainer()
                let context = container.viewContext
                let expenses = (try? context.count(for: NSFetchRequest<NSFetchRequestResult>(entityName: "Expense"))) ?? -1
                let categories = (try? context.count(for: NSFetchRequest<NSFetchRequestResult>(entityName: "Category"))) ?? -1
                let budgets = (try? context.count(for: NSFetchRequest<NSFetchRequestResult>(entityName: "MonthlyBudget"))) ?? -1
                print("storecheck store=\(container.persistentStoreDescriptions.first?.url?.path ?? "-") expenses=\(expenses) categories=\(categories) budgets=\(budgets)")
                exit(expenses >= 0 && categories >= 0 && budgets >= 0 ? 0 : 1)
            }
            return
        }
        // 确保数据层与时钟已启动
        _ = AppModel.shared
        // 注册全局快捷键（默认 ⌘⇧E，可在设置中自定义）
        HotkeyManager.shared.start {
            FloatingPanelController.shared.toggle()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            NSApp.activate(ignoringOtherApps: true)
            if let window = NSApp.windows.first(where: { $0.title == "BudgetPulse" || $0.identifier?.rawValue == "main" }) {
                window.makeKeyAndOrderFront(nil)
            }
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        MCPServer.shared.stop()
    }
}
