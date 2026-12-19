import SwiftUI

@main
struct BudgetPulseApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    /// 诊断模式（自检 / 云同步端到端 / 存储检查）不初始化全局 AppModel，避免读写用户真实账本
    static let isDiagnosticMode: Bool = {
        let args = CommandLine.arguments
        return args.contains("--selftest") || args.contains("--cloudsync-e2e") || args.contains("--storecheck")
    }()

    private let model: AppModel? = BudgetPulseApp.isDiagnosticMode ? nil : AppModel.shared

    var body: some Scene {
        // 主窗口：NavigationSplitView
        WindowGroup("BudgetPulse", id: "main") {
            if let model {
                MainWindowView()
                    .environment(model)
                    .frame(minWidth: 1020, minHeight: 660)
            } else {
                Color.clear.frame(width: 1, height: 1)
            }
        }
        .defaultSize(width: 1220, height: 800)
        .windowToolbarStyle(.unified(showsTitle: true))

        // 菜单栏常驻：实时剩余预算 + 快速记账弹窗（宽 320pt）
        MenuBarExtra {
            if let model {
                QuickAddPopoverView()
                    .environment(model)
            }
        } label: {
            if let model {
                MenuBarLabelView()
                    .environment(model)
            }
        }
        .menuBarExtraStyle(.window)
    }
}
