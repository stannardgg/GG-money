import SwiftUI

/// 菜单栏常驻标签：应用图标 + 实时剩余预算（随每笔录入自动更新，并按阈值变色预警）。
struct MenuBarLabelView: View {
    @Environment(AppModel.self) private var model
    private var budgets: [MonthlyBudget] { model.allBudgets }
    private var expenses: [Expense] { model.allExpensesSorted }
    @AppStorage(AppStorageKeys.menuBarDisplayMode) private var displayModeRaw: String = MenuBarDisplayMode.remaining.rawValue

    var body: some View {
        let now = model.now
        let monthKey = model.currentMonthKey
        let summary = BudgetService.summary(
            monthKey: monthKey,
            budgets: model.allBudgets,
            expenses: model.allExpensesSorted,
            categories: [],
            now: now
        )
        let mode = MenuBarDisplayMode(rawValue: displayModeRaw) ?? .remaining
        Image(nsImage: MenuBarLabelRenderer.makeImage(mode: mode, summary: summary))
            .renderingMode(.original)
            .accessibilityLabel("本月剩余预算 \(Formatters.currency(summary.remaining))")
    }
}
