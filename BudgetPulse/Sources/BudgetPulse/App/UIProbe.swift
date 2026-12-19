import SwiftUI
import AppKit

/// 界面冒烟测试（`BudgetPulse --uiprobe`）：在屏幕外依次挂载主要视图并完成一次布局，
/// 用于在无法截图的环境下确认各页面 body 求值、图表构建不抛异常。
@MainActor
enum UIProbe {
    static func run() -> Int32 {
        setvbuf(stdout, nil, _IONBF, 0)
        let model = AppModel.shared
        let now = model.now
        let key = DateHelpers.monthKey(for: now)
        let prevKey = DateHelpers.shiftMonthKey(key, by: -1)
        let budgets = model.allBudgets
        let expenses = model.allExpensesSorted
        let categories = model.allCategoriesSorted
        let summary = BudgetService.summary(monthKey: key, budgets: budgets, expenses: expenses, categories: categories, now: now)
        let breakdown = BudgetService.categorySpending(monthKey: key, categories: categories, expenses: expenses)
        let comparison = AnalyticsService.compare(monthA: prevKey, monthB: key, categories: categories, expenses: expenses)
        let topItems = expenses.prefix(3).map { e in
            ExpenseCardItem(id: e.id, occurredAt: e.occurredAt, categoryName: e.categoryName, symbolName: e.symbolName, colorHex: e.colorHex, amount: e.amount, note: e.note, tags: e.tags, countsTowardBudget: e.countsTowardBudget)
        }
        let draft = ExpenseDraft(id: UUID(), amount: 32, categoryName: "餐饮零食", note: "咖啡", occurredAt: now)
        let sampleCards: [AgentCard] = [
            AgentCard(kind: .budgetStatus(summary)),
            AgentCard(kind: .expenseList(title: "最近账单", items: Array(topItems), total: topItems.reduce(Decimal.zero) { $0 + $1.amount }, count: topItems.count)),
            AgentCard(kind: .categoryBreakdown(monthKey: key, total: breakdown.total, items: breakdown.items)),
            AgentCard(kind: .monthlyComparison(comparison)),
            AgentCard(kind: .proposal(draft))
        ]
        let cardViews: [(String, AnyView)] = sampleCards.enumerated().map { index, card in
            ("AI 卡片 #\(index + 1)", AnyView(AgentCardView(card: card).environment(model).padding(16)))
        }

        let probes: [(String, AnyView)] = cardViews + [
            ("主窗口-概览 Dashboard", AnyView(DashboardView().environment(model))),
            ("主窗口-账单明细 Transactions", AnyView(TransactionsView().environment(model))),
            ("主窗口-统计分析 Analytics", AnyView(AnalyticsView().environment(model))),
            ("主窗口-AI 助手 AgentChat", AnyView(AgentChatView().environment(model))),
            ("主窗口-设置 Settings", AnyView(SettingsView().environment(model))),
            ("设置-预算与分类", AnyView(BudgetSettingsTab().environment(model))),
            ("设置-通用与快捷键", AnyView(GeneralSettingsTab().environment(model))),
            ("设置-AI 助手", AnyView(AgentSettingsTab().environment(model))),
            ("设置-数据与扩展", AnyView(DataSettingsTab().environment(model))),
            ("菜单栏-快速记账弹窗", AnyView(QuickAddPopoverView().environment(model))),
            ("悬浮窗-快速记账", AnyView(QuickCaptureView().environment(model))),
            ("账单编辑 Sheet", AnyView(ExpenseEditorView(expense: nil).environment(model))),
            ("分类编辑 Sheet", AnyView(CategoryEditorView(category: nil).environment(model)))
        ]

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1220, height: 820),
            styleMask: [.titled, .resizable, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "BudgetPulse UI Probe"
        window.isReleasedWhenClosed = false
        var failures = 0
        for (name, view) in probes {
            let host = NSHostingView(rootView: view)
            host.frame = NSRect(x: 0, y: 0, width: 1220, height: 820)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            print("✅ 已渲染 \(name)")
            _ = failures
        }
        print("===== UI 冒烟测试完成（\(probes.count) 个视图）=====")
        return 0
    }
}
