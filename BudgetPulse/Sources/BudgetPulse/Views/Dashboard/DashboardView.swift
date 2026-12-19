import SwiftUI

/// 本月概览（Dashboard）：剩余预算 KPI、预算燃尽图、最近账单与分类速览。
struct DashboardView: View {
    @Environment(AppModel.self) private var model
    private var expenses: [Expense] { model.allExpensesSorted }
    private var budgets: [MonthlyBudget] { model.allBudgets }
    private var categories: [Category] { model.allCategoriesSorted }
    @AppStorage(AppStorageKeys.sampleDataActive) private var sampleDataActive = false

    @BPState private var showSampleBanner = true
    @BPState private var showAddSheet = false

    var body: some View {
        let now = model.now
        let startDay = model.monthStartDay
        let key = model.currentMonthKey
        let summary = BudgetService.summary(monthKey: key, budgets: budgets, expenses: expenses, categories: categories, now: now)
        let points = BudgetService.burndown(monthKey: key, budgets: budgets, expenses: expenses, now: now)
        let monthExpenses = BudgetService.expenses(inMonth: key, from: expenses)
        let breakdown = BudgetService.categorySpending(monthKey: key, categories: categories, expenses: expenses).items

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header(summary, now: now, key: key, startDay: startDay)
                if sampleDataActive && showSampleBanner {
                    sampleBanner
                }
                kpiRow(summary)
                BurndownChartCard(summary: summary, points: points)
                HStack(alignment: .top, spacing: 16) {
                    RecentExpensesCard(expenses: Array(monthExpenses.prefix(6)), onShowAll: { model.selectedSection = .transactions })
                    CategoryShareCard(items: breakdown, monthKey: key, startDay: startDay, onShowAll: { model.selectedSection = .analytics })
                        .frame(width: 336)
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 32)
        }
        .background(Theme.pageBackground)
        .sheet(isPresented: $showAddSheet) {
            ExpenseEditorView(expense: nil)
        }
    }

    // MARK: - 页头

    private func header(_ summary: BudgetSummary, now: Date, key: String, startDay: Int) -> some View {
        let periodLabel = startDay == 1
            ? DateHelpers.monthTitle(key)
            : "\(DateHelpers.cycleRangeText(forMonthKey: key, startDay: startDay))（每月\(startDay)日起）"
        return PageHeader(
            title: "本月概览",
            subtitle: "\(periodLabel) · 已记录 \(summary.countedExpenseCount) 笔额外开支 · 状态：\(summary.status.label)"
        ) {
            HStack(spacing: 10) {
                HStack(spacing: 5) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.brand)
                    Text("月起点")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Picker("每月起始日", selection: Binding(
                        get: { model.monthStartDay },
                        set: { model.monthStartDay = $0 }
                    )) {
                        ForEach(1...31, id: \.self) { day in
                            Text("每月 \(day) 号").tag(day)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 96)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.subtleFill))
                .help("选择每月预算统计的起始日期，切换后实时刷新本月开支与预算进度")

                Button {
                    model.selectedSection = .agent
                } label: {
                    Label("问问 AI", systemImage: "sparkles")
                }
                .buttonStyle(SecondaryButtonStyle())

                Button {
                    showAddSheet = true
                } label: {
                    Label("记一笔", systemImage: "plus")
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
    }

    private var sampleBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles.rectangle.stack.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.gold)
            VStack(alignment: .leading, spacing: 1) {
                Text("当前展示的是示例数据")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("已预置近 6 个月的示例账单与预算，方便体验图表与 AI 助手联动。清空后即可开始记录自己的账本。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("清空示例数据，开始记账") {
                model.repo.clearAllData(now: Date())
                model.bump()
                showSampleBanner = false
            }
            .buttonStyle(PrimaryButtonStyle(color: Theme.gold, horizontalPadding: 12, verticalPadding: 6))

            Button("知道了") {
                showSampleBanner = false
            }
            .buttonStyle(SecondaryButtonStyle(horizontalPadding: 10, verticalPadding: 6))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.gold.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Theme.gold.opacity(0.3), lineWidth: 1)
        )
    }

    // MARK: - KPI 卡片行

    private func kpiRow(_ summary: BudgetSummary) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 3), spacing: 14) {
            RemainingKPICard(summary: summary)
            KPICard(
                title: "本月已支出",
                symbolName: "arrow.up.right.circle.fill",
                tint: Theme.gold,
                value: Formatters.currency(summary.spent),
                valueColor: .primary,
                subtitle: spentSubtitle(summary)
            )
            KPICard(
                title: "今日 / 本周支出",
                symbolName: "calendar.circle.fill",
                tint: Color(hex: "#0A84FF"),
                value: Formatters.currency(summary.todaySpent),
                valueColor: .primary,
                subtitle: "本周合计 \(Formatters.currency(summary.weekSpent))"
            )
        }
    }

    private func spentSubtitle(_ summary: BudgetSummary) -> String {
        let elapsed = summary.daysLeft > 0 ? max(summary.daysInMonth - summary.daysLeft + 1, 1) : summary.daysInMonth
        let avg = summary.spent / Decimal(max(elapsed, 1))
        return "日均 \(Formatters.currency(avg.rounded(2))) · 共 \(summary.daysInMonth) 天"
    }
}

// MARK: - KPI 卡片

struct RemainingKPICard: View {
    let summary: BudgetSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: "wallet.bifold.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(summary.status.color)
                Text("本月剩余预算")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 2)
                HStack(spacing: 3) {
                    Image(systemName: summary.status.symbolName)
                        .font(.system(size: 9, weight: .semibold))
                    Text(summary.status.label)
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .foregroundStyle(summary.status.color)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(summary.status.color.opacity(0.14)))
            }

            if summary.totalLimit > 0 {
                Text(Formatters.currency(summary.remaining))
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(summary.remaining < 0 ? Theme.danger : summary.status.color)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                ProgressBarView(value: summary.usageRatio, color: summary.status.color, height: 7)
                HStack {
                    Text("已用 \(Formatters.percent(summary.usagePercent, digits: 0))")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer(minLength: 4)
                    Text(summary.daysLeft > 0 ? "本月还剩 \(summary.daysLeft) 天" : "本月已结束")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("尚未设置")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
                Text("请前往「预算与设置」填写本月总预算")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [summary.status.color.opacity(0.16), Theme.cardBackground],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(summary.status.color.opacity(0.28), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.04), radius: 10, x: 0, y: 4)
    }
}

struct KPICard: View {
    let title: String
    let symbolName: String
    let tint: Color
    let value: String
    var valueColor: Color = .primary
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: symbolName)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            Text(value)
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(valueColor)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(16)
        .cardStyle(padding: 0)
    }
}

// MARK: - 最近账单卡片

struct RecentExpensesCard: View {
    let expenses: [Expense]
    let onShowAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                CardTitle(title: "最近账单", subtitle: "本月最新 \(expenses.count) 笔", symbolName: "clock.arrow.circlepath", tint: Theme.brand)
                Button("全部明细 →") { onShowAll() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.brand)
            }
            if expenses.isEmpty {
                EmptyStateView(symbolName: "tray", title: "本月还没有额外开支", message: "点击右上角「记一笔」记下第一笔开支；也可以按 ⌘⇧E 随时呼出悬浮记账窗。")
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(expenses.enumerated()), id: \.element.id) { index, expense in
                        ExpenseRowCompact(expense: expense)
                            .padding(.vertical, 9)
                        if index < expenses.count - 1 {
                            Divider().opacity(0.55)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardStyle()
    }
}

/// 紧凑账单行（概览 / 弹窗复用样式近似）
struct ExpenseRowCompact: View {
    let expense: Expense

    var body: some View {
        HStack(spacing: 10) {
            CategoryIconBadge(symbolName: expense.symbolName, colorHex: expense.colorHex, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(expense.note.isEmpty ? expense.categoryName : expense.note)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                    if !expense.countsTowardBudget {
                        PillTag(text: "不计入预算", color: .secondary)
                    }
                    ForEach(expense.tags.prefix(2), id: \.self) { tag in
                        PillTag(text: "#\(tag)", color: Color(hex: expense.colorHex))
                    }
                }
                Text("\(expense.categoryName) · \(DateHelpers.friendlyDay(expense.occurredAt)) \(DateHelpers.timeString(expense.occurredAt))")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Text("-\(Formatters.currency(expense.amount))")
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(expense.countsTowardBudget ? .primary : .secondary)
        }
    }
}

// MARK: - 分类消费速览卡片

struct CategoryShareCard: View {
    let items: [CategorySpending]
    let monthKey: String
    var startDay: Int = DateHelpers.monthStartDay
    let onShowAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "分类消费速览", subtitle: DateHelpers.shortCycleTitle(monthKey, startDay: startDay), symbolName: "chart.pie.fill", tint: Theme.gold)
            if items.isEmpty {
                EmptyStateView(symbolName: "chart.pie", title: "暂无消费构成", message: "记录几笔额外开支后，这里会显示各分类的占比。")
            } else {
                VStack(spacing: 11) {
                    ForEach(items.prefix(4)) { item in
                        VStack(spacing: 5) {
                            HStack(spacing: 6) {
                                Circle().fill(Color(hex: item.colorHex)).frame(width: 7, height: 7)
                                Text(item.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                Spacer(minLength: 4)
                                Text(Formatters.currency(item.amount))
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .monospacedDigit()
                                Text(Formatters.percent(item.share * 100, digits: 0))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 36, alignment: .trailing)
                            }
                            ProgressBarView(value: item.share, color: Color(hex: item.colorHex), height: 5)
                        }
                    }
                }
                if items.count > 4 {
                    Text("另有 \(items.count - 4) 个分类，合计占比 \(Formatters.percent(items.dropFirst(4).reduce(0) { $0 + $1.share } * 100, digits: 0))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Button("查看完整统计分析 →") { onShowAll() }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Theme.brand)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardStyle()
    }
}
