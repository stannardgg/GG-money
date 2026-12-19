import SwiftUI

/// 主窗口：原生 NavigationSplitView（侧边栏 + 详情区）
struct MainWindowView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 208, ideal: 220, max: 260)
        } detail: {
            detailContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.pageBackground)
        }
        .navigationSplitViewStyle(.balanced)
        .background(Theme.pageBackground)
        .environment(model)
    }

    @ViewBuilder
    private var detailContent: some View {
        switch model.selectedSection {
        case .dashboard:
            DashboardView()
        case .transactions:
            TransactionsView()
        case .analytics:
            AnalyticsView()
        case .agent:
            AgentChatView()
        case .settings:
            SettingsView()
        }
    }
}

/// 自定义侧边栏
struct SidebarView: View {
    @Environment(AppModel.self) private var model
    private var budgets: [MonthlyBudget] { model.allBudgets }
    private var expenses: [Expense] { model.allExpensesSorted }

    var body: some View {
        VStack(spacing: 0) {
            // 品牌区
            HStack(spacing: 10) {
                Image(nsImage: BrandAssets.cornerIcon)
                    .resizable()
                    .frame(width: 36, height: 36)
                    .shadow(color: Theme.brand.opacity(0.25), radius: 5, y: 2)
                VStack(alignment: .leading, spacing: 1) {
                    Text("BudgetPulse")
                        .font(.system(size: 15.5, weight: .bold, design: .rounded))
                    Text("本月额外开支管家")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.top, 16)
            .padding(.bottom, 10)

            List(selection: Binding<SidebarSection?>(
                get: { model.selectedSection },
                set: { newValue in
                    if let newValue { model.selectedSection = newValue }
                }
            )) {
                Section("工作台") {
                    ForEach([SidebarSection.dashboard, .transactions, .analytics, .agent]) { section in
                        SidebarRow(section: section, badge: badgeText(for: section))
                            .tag(section as SidebarSection)
                    }
                }
                Section("配置") {
                    SidebarRow(section: .settings, badge: nil)
                        .tag(SidebarSection.settings)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)

            Spacer(minLength: 0)
            miniBudgetFooter
        }
        .background(Theme.pageBackground)
    }

    private func badgeText(for section: SidebarSection) -> String? {
        guard section == .dashboard else { return nil }
        let now = model.now
        let key = model.currentMonthKey
        let summary = BudgetService.summary(monthKey: key, budgets: budgets, expenses: expenses, categories: [], now: now)
        guard summary.totalLimit > 0 else { return nil }
        return Formatters.currencyCompact(summary.remaining)
    }

    private var miniBudgetFooter: some View {
        let now = model.now
        let startDay = model.monthStartDay
        let key = model.currentMonthKey
        let summary = BudgetService.summary(monthKey: key, budgets: budgets, expenses: expenses, categories: [], now: now)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(DateHelpers.cycleTitle(key, startDay: startDay))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                HStack(spacing: 3) {
                    Circle().fill(summary.status.color).frame(width: 6, height: 6)
                    Text(summary.status.label)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(summary.status.color)
                }
            }
            if summary.totalLimit > 0 {
                Text("剩余 \(Formatters.currency(summary.remaining))")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(summary.remaining < 0 ? Theme.danger : .primary)
                    .monospacedDigit()
                ProgressBarView(value: summary.usageRatio, color: summary.status.color, height: 6)
                Text("已用 \(Formatters.percent(summary.usagePercent, digits: 0)) · \(summary.daysLeft > 0 ? "本月还剩 \(summary.daysLeft) 天" : "本月已结束")")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } else {
                Text("尚未设置本月预算")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Button("去设置预算") { model.selectedSection = .settings }
                    .buttonStyle(PrimaryButtonStyle(horizontalPadding: 10, verticalPadding: 5))
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Theme.stroke, lineWidth: 1)
        )
        .padding(12)
    }
}

struct SidebarRow: View {
    let section: SidebarSection
    let badge: String?

    var body: some View {
        let color = Color(hex: section.tintHex)
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(color.opacity(0.17))
                Image(systemName: section.symbolName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(color)
            }
            .frame(width: 24, height: 24)
            Text(section.title)
                .font(.system(size: 13.5, weight: .medium))
            Spacer(minLength: 4)
            if let badge {
                Text(badge)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.vertical, 2)
    }
}
