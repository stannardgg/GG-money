import SwiftUI
import Charts

/// 统计分析：时间范围切换（本月 / 近3月 / 全年）、分类占比环形图、日/周/月柱状图、近 6 月趋势、大额 Top 5 与高频分类。
struct AnalyticsView: View {
    @Environment(AppModel.self) private var model
    private var expenses: [Expense] { model.allExpensesSorted }
    private var budgets: [MonthlyBudget] { model.allBudgets }
    private var categories: [Category] { model.allCategoriesSorted }

    @BPState private var range: SpendingRange = .month
    @BPState private var selectedAngle: Double?
    @BPState private var selectedCategoryName: String?
    @BPState private var barSelection: Date?

    var body: some View {
        let now = model.now
        let startDay = model.monthStartDay
        let currentKey = model.currentMonthKey
        let rangeExpenses = AnalyticsService.expenses(in: range, expenses: expenses, now: now)
        let total = rangeExpenses.reduce(Decimal.zero) { $0 + $1.amount }
        let breakdown = AnalyticsService.categoryBreakdown(in: range, expenses: expenses, categories: categories, now: now)
        let buckets = AnalyticsService.buckets(for: range, expenses: expenses, now: now)
        let topExpenses = Array(rangeExpenses.sorted { $0.amount > $1.amount }.prefix(5))
        let trend = AnalyticsService.monthlyTrend(months: 6, budgets: budgets, expenses: expenses, now: now)
        let rangeLabel = (range == .month && startDay != 1)
            ? "本月（\(DateHelpers.cycleRangeText(forMonthKey: currentKey, startDay: startDay))）"
            : range.rawValue

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageHeader(
                    title: "统计分析",
                    subtitle: "\(rangeLabel) · 计入预算 \(rangeExpenses.count) 笔 · 合计 \(Formatters.currency(total))"
                ) {
                    Picker("时间范围", selection: $range) {
                        ForEach(SpendingRange.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                }

                HStack(alignment: .top, spacing: 16) {
                    VStack(spacing: 16) {
                        DonutChartCard(
                            items: breakdown,
                            total: total,
                            range: range,
                            selectedAngle: $selectedAngle,
                            selectedCategoryName: $selectedCategoryName
                        )
                        if let name = selectedCategoryName {
                            FilteredCategoryCard(
                                name: name,
                                expenses: rangeExpenses.filter { $0.categoryName == name },
                                onClear: {
                                    selectedCategoryName = nil
                                    selectedAngle = nil
                                }
                            )
                        }
                    }
                    TopExpensesCard(expenses: topExpenses, total: total, range: range)
                        .frame(width: 340)
                }

                ExpenseBarsCard(buckets: buckets, range: range, selection: $barSelection)

                HStack(alignment: .top, spacing: 16) {
                    MonthlyTrendCard(points: trend)
                    FrequentCategoriesCard(expenses: rangeExpenses)
                        .frame(width: 340)
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 32)
        }
        .background(Theme.pageBackground)
        .onChange(of: range) { _, _ in
            selectedCategoryName = nil
            selectedAngle = nil
            barSelection = nil
        }
        .onChange(of: selectedAngle) { _, newValue in
            guard let newValue else { return }
            let totalValue = breakdown.reduce(0.0) { $0 + $1.amount.doubleValue }
            guard totalValue > 0 else { return }
            var cumulative = 0.0
            for item in breakdown {
                cumulative += item.amount.doubleValue
                if newValue <= cumulative + 0.0001 {
                    selectedCategoryName = item.name
                    break
                }
            }
        }
    }
}

// MARK: - 分类占比环形图

struct DonutChartCard: View {
    let items: [CategorySpending]
    let total: Decimal
    let range: SpendingRange
    @Binding var selectedAngle: Double?
    @Binding var selectedCategoryName: String?

    private var selectedItem: CategorySpending? {
        guard let selectedCategoryName else { return nil }
        return items.first(where: { $0.name == selectedCategoryName })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "分类占比", subtitle: "点击扇区或图例筛选下方明细", symbolName: "chart.pie.fill", tint: Theme.gold)

            if items.isEmpty {
                EmptyStateView(symbolName: "chart.pie", title: "暂无支出数据", message: "\(range.rawValue)还没有计入预算的额外开支。")
            } else {
                HStack(alignment: .center, spacing: 18) {
                    ZStack {
                        Chart(items) { item in
                            SectorMark(
                                angle: .value("金额", item.amount.doubleValue),
                                innerRadius: .ratio(0.62),
                                angularInset: 1.5
                            )
                            .cornerRadius(5)
                            .foregroundStyle(Color(hex: item.colorHex))
                            .opacity(selectedCategoryName == nil || selectedCategoryName == item.name ? 1 : 0.25)
                        }
                        .chartLegend(.hidden)
                        .chartAngleSelection(value: $selectedAngle)
                        .frame(width: 212, height: 212)

                        VStack(spacing: 2) {
                            Text(selectedCategoryName ?? "合计支出")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Text(Formatters.currency(selectedItem?.amount ?? total))
                                .font(.system(size: 19, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.55)
                            Text(selectedItem.map { "\($0.count) 笔 · 占比 \(Formatters.percent($0.share * 100))" } ?? "\(items.count) 个分类")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .frame(width: 116)
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(items.prefix(6)) { item in
                            Button {
                                selectedCategoryName = (selectedCategoryName == item.name) ? nil : item.name
                                if selectedCategoryName == nil { selectedAngle = nil }
                            } label: {
                                HStack(spacing: 7) {
                                    Circle()
                                        .fill(Color(hex: item.colorHex))
                                        .frame(width: 8, height: 8)
                                    Text(item.name)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text(Formatters.currency(item.amount))
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .monospacedDigit()
                                    Text(Formatters.percent(item.share * 100))
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                        .frame(width: 46, alignment: .trailing)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(selectedCategoryName == item.name ? Color(hex: item.colorHex).opacity(0.13) : Color.clear)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        if items.count > 6 {
                            Text("其余 \(items.count - 6) 个分类合计占比 \(Formatters.percent(items.dropFirst(6).reduce(0) { $0 + $1.share } * 100))")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 216)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardStyle()
    }
}

// MARK: - 扇区筛选后的明细

struct FilteredCategoryCard: View {
    let name: String
    let expenses: [Expense]
    let onClear: () -> Void

    var body: some View {
        let total = expenses.reduce(Decimal.zero) { $0 + $1.amount }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "line.3.horizontal.decrease.circle.fill")
                    .foregroundStyle(Theme.brand)
                Text("已筛选：\(name)")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                Text("\(expenses.count) 笔 · 合计 \(Formatters.currency(total))")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                Button("清除筛选") { onClear() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.brand)
            }
            if expenses.isEmpty {
                Text("该分类在此时间范围内没有账单。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(expenses.prefix(8).enumerated()), id: \.element.id) { index, expense in
                        ExpenseRowCompact(expense: expense)
                            .padding(.vertical, 8)
                        if index < min(expenses.count, 8) - 1 {
                            Divider().opacity(0.5)
                        }
                    }
                }
                if expenses.count > 8 {
                    Text("仅展示最近 8 笔，共 \(expenses.count) 笔，可在「账单明细」中查看全部。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }
}

// MARK: - 大额开支 Top 5

struct TopExpensesCard: View {
    let expenses: [Expense]
    let total: Decimal
    let range: SpendingRange

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "大额开支 Top 5", subtitle: "\(range.rawValue) · 按金额降序", symbolName: "flame.fill", tint: Theme.danger)

            if expenses.isEmpty {
                EmptyStateView(symbolName: "flame", title: "暂无大额开支", message: "\(range.rawValue)还没有计入预算的开支记录。")
            } else {
                VStack(spacing: 13) {
                    ForEach(Array(expenses.enumerated()), id: \.element.id) { index, expense in
                        HStack(spacing: 9) {
                            Text("\(index + 1)")
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundStyle(index == 0 ? Color.white : Color.secondary)
                                .frame(width: 20, height: 20)
                                .background(Circle().fill(index == 0 ? Theme.gold : Theme.subtleFill))
                            CategoryIconBadge(symbolName: expense.symbolName, colorHex: expense.colorHex, size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(expense.note.isEmpty ? expense.categoryName : expense.note)
                                    .font(.system(size: 13, weight: .medium))
                                    .lineLimit(1)
                                Text("\(expense.categoryName) · \(DateHelpers.friendlyDay(expense.occurredAt))")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(Formatters.currency(expense.amount))
                                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                if total > 0 {
                                    Text("占 \(Formatters.percent(expense.amount.doubleValue / total.doubleValue * 100))")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
                if let top = expenses.first, total > 0 {
                    Divider().opacity(0.6)
                    HStack(spacing: 6) {
                        Image(systemName: "lightbulb.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.gold)
                        Text("最大单笔占总支出的 \(Formatters.percent(top.amount.doubleValue / total.doubleValue * 100))，前 5 笔合计占 \(Formatters.percent(expenses.reduce(Decimal.zero) { $0 + $1.amount }.doubleValue / total.doubleValue * 100))")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardStyle()
    }
}

// MARK: - 每日 / 每周 / 每月支出柱状图

struct ExpenseBarsCard: View {
    let buckets: [TimeBucket]
    let range: SpendingRange
    @Binding var selection: Date?

    private var title: String {
        switch range {
        case .month: return "每日支出"
        case .threeMonths: return "每周支出"
        case .year: return "每月支出"
        }
    }

    private var subtitle: String {
        switch range {
        case .month: return "按日查看消费高峰，橙色为周末"
        case .threeMonths: return "近 3 个月按周汇总"
        case .year: return "全年按月汇总"
        }
    }

    private var step: TimeInterval {
        switch range {
        case .month: return 86_400
        case .threeMonths: return 7 * 86_400
        case .year: return 31 * 86_400
        }
    }

    private var yMax: Double {
        let maxValue = buckets.map(\.amount).max() ?? 0
        return max(maxValue * 1.22, 50)
    }

    private var xDomain: ClosedRange<Date> {
        let start = buckets.first?.start ?? Date()
        let end = (buckets.last?.start ?? start).addingTimeInterval(step)
        return start <= end ? start...end : start...start.addingTimeInterval(step)
    }

    private var selectedBucket: TimeBucket? {
        guard let selection else { return nil }
        return buckets.min { abs($0.start.timeIntervalSince(selection)) < abs($1.start.timeIntervalSince(selection)) }
    }

    private var hasWeekendData: Bool { range == .month }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                CardTitle(title: title, subtitle: subtitle, symbolName: "chart.bar.fill", tint: Theme.brand)
                Spacer(minLength: 8)
                if let bucket = selectedBucket {
                    Text("\(bucketTitle(bucket)) · \(Formatters.currency(Decimal(bucket.amount))) · \(bucket.count) 笔")
                        .font(.system(size: 11.5, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                } else {
                    Text("鼠标移入柱状图查看明细")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }

            if hasWeekendData {
                HStack(spacing: 14) {
                    legendItem(color: Theme.brand, text: "工作日")
                    legendItem(color: Color(hex: "#F0A63A"), text: "周末")
                    Spacer()
                }
            }

            if buckets.allSatisfy({ $0.amount == 0 }) {
                EmptyStateView(symbolName: "chart.bar", title: "暂无支出数据", message: "\(range.rawValue)还没有计入预算的额外开支。")
            } else {
                Chart(buckets) { bucket in
                    BarMark(
                        x: .value("时间", bucket.start),
                        y: .value("支出", bucket.amount),
                        width: .ratio(range == .month ? 0.56 : 0.42)
                    )
                    .foregroundStyle(barColor(bucket))
                    .cornerRadius(4)
                    .opacity(selectedBucket == nil || selectedBucket?.id == bucket.id ? 1 : 0.3)
                }
                .chartXScale(domain: xDomain)
                .chartYScale(domain: 0...yMax)
                .chartXSelection(value: $selection)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 8)) { value in
                        AxisGridLine().foregroundStyle(Color.primary.opacity(0.05))
                        AxisTick(length: 3).foregroundStyle(Color.secondary.opacity(0.4))
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text(axisLabel(date))
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine().foregroundStyle(Color.primary.opacity(0.06))
                        AxisValueLabel {
                            if let number = value.as(Double.self) {
                                Text(Formatters.axisCurrency(number))
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(height: 210)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func barColor(_ bucket: TimeBucket) -> Color {
        if range == .month {
            return bucket.isWeekend ? Color(hex: "#F0A63A") : Theme.brand
        }
        return Theme.brand
    }

    private func legendItem(color: Color, text: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9)
            Text(text).font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
    }

    private func axisLabel(_ date: Date) -> String {
        let comps = DateHelpers.calendar.dateComponents([.month, .day], from: date)
        switch range {
        case .month:
            return DateHelpers.monthStartDay == 1
                ? "\(comps.day ?? 1)日"
                : "\(comps.month ?? 1)/\(comps.day ?? 1)"
        case .threeMonths: return "\(comps.month ?? 1)/\(comps.day ?? 1)"
        case .year: return "\(comps.month ?? 1)月"
        }
    }

    private func bucketTitle(_ bucket: TimeBucket) -> String {
        let comps = DateHelpers.calendar.dateComponents([.month, .day], from: bucket.start)
        switch range {
        case .month:
            return "\(comps.month ?? 1)月\(comps.day ?? 1)日"
        case .threeMonths:
            return "\(comps.month ?? 1)月\(comps.day ?? 1)日起的一周"
        case .year:
            return "\(comps.month ?? 1)月"
        }
    }
}

// MARK: - 近 6 个月趋势

struct MonthlyTrendCard: View {
    let points: [MonthTrendPoint]

    private var yMax: Double {
        let values: [Double] = points.flatMap { point -> [Double] in [point.spent, point.limit ?? 0] }
        return max((values.max() ?? 0) * 1.22, 100)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "月度趋势", subtitle: "近 6 个月额外开支 vs 预算上限", symbolName: "chart.bar.xaxis", tint: Theme.brand)

            HStack(spacing: 14) {
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(Theme.brand).frame(width: 9, height: 9)
                    Text("实际支出").font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                HStack(spacing: 5) {
                    Rectangle().fill(Theme.gold).frame(width: 16, height: 2)
                    Text("预算上限").font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                Spacer()
            }

            Chart {
                ForEach(points) { point in
                    BarMark(
                        x: .value("月份", point.label),
                        y: .value("金额", point.spent),
                        width: .ratio(0.46)
                    )
                    .foregroundStyle(by: .value("类型", "实际支出"))
                    .cornerRadius(5)
                }
                ForEach(points) { point in
                    if let limit = point.limit {
                        LineMark(
                            x: .value("月份", point.label),
                            y: .value("金额", limit)
                        )
                        .foregroundStyle(by: .value("类型", "预算上限"))
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4]))
                        .interpolationMethod(.monotone)
                        PointMark(
                            x: .value("月份", point.label),
                            y: .value("金额", limit)
                        )
                        .foregroundStyle(by: .value("类型", "预算上限"))
                        .symbolSize(34)
                    }
                }
            }
            .chartForegroundStyleScale(["实际支出": Theme.brand, "预算上限": Theme.gold])
            .chartLegend(.hidden)
            .chartYScale(domain: 0...yMax)
            .chartXAxis {
                AxisMarks { value in
                    AxisTick(length: 3).foregroundStyle(Color.secondary.opacity(0.4))
                    AxisValueLabel {
                        if let label = value.as(String.self) {
                            Text(label)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.06))
                    AxisValueLabel {
                        if let number = value.as(Double.self) {
                            Text(Formatters.axisCurrency(number))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .frame(height: 186)

            Divider().opacity(0.6)

            // 各月实际支出与预算达成率
            HStack(spacing: 6) {
                ForEach(points) { point in
                    VStack(spacing: 4) {
                        Text(point.label)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        Text(Formatters.currencyCompact(Decimal(point.spent)))
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        if let rate = point.achievementRate {
                            Text(Formatters.percent(rate, digits: 0))
                                .font(.system(size: 10, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(point.isOverBudget ? Theme.danger : Theme.brand)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill((point.isOverBudget ? Theme.danger : Theme.brand).opacity(0.12)))
                        } else {
                            Text("未设预算")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.tertiary)
                                .padding(.vertical, 2)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(point.isCurrentMonth ? Theme.brand.opacity(0.09) : Color.clear)
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardStyle()
    }
}

// MARK: - 高频分类

struct FrequentCategoryRow: Identifiable {
    let id: String
    let name: String
    let symbolName: String
    let colorHex: String
    let count: Int
    let total: Decimal
    let ratio: Double
}

struct FrequentCategoriesCard: View {
    let expenses: [Expense]

    private var rows: [FrequentCategoryRow] {
        var map: [String: (symbolName: String, colorHex: String, count: Int, total: Decimal)] = [:]
        for expense in expenses {
            var entry = map[expense.categoryName] ?? (expense.symbolName, expense.colorHex, 0, .zero)
            entry.count += 1
            entry.total += expense.amount
            map[expense.categoryName] = entry
        }
        let maxCount = max(map.values.map(\.count).max() ?? 1, 1)
        return map.map { key, value in
            FrequentCategoryRow(
                id: key,
                name: key,
                symbolName: value.symbolName,
                colorHex: value.colorHex,
                count: value.count,
                total: value.total,
                ratio: Double(value.count) / Double(maxCount)
            )
        }
        .sorted { $0.count == $1.count ? $0.total > $1.total : $0.count > $1.count }
        .prefix(5)
        .map { $0 }
    }

    var body: some View {
        let totalCount = expenses.count
        let totalAmount = expenses.reduce(Decimal.zero) { $0 + $1.amount }
        let avg = totalCount > 0 ? totalAmount / Decimal(totalCount) : 0
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "高频分类", subtitle: "按消费笔数", symbolName: "flame.fill", tint: Color(hex: "#FF9500"))

            if rows.isEmpty {
                EmptyStateView(symbolName: "flame", title: "暂无消费记录", message: "记录几笔额外开支后，这里会显示最常消费的分类。")
            } else {
                VStack(spacing: 13) {
                    ForEach(rows) { row in
                        VStack(spacing: 5) {
                            HStack(spacing: 8) {
                                CategoryIconBadge(symbolName: row.symbolName, colorHex: row.colorHex, size: 28)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(row.name)
                                        .font(.system(size: 12.5, weight: .semibold))
                                    Text("\(row.count) 笔 · 合计 \(Formatters.currency(row.total))")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                                Spacer(minLength: 4)
                                Text("均价 \(Formatters.currency((row.total / Decimal(max(row.count, 1))).rounded(2)))")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            ProgressBarView(value: row.ratio, color: Color(hex: row.colorHex), height: 5)
                        }
                    }
                }
                Spacer(minLength: 0)
                Divider().opacity(0.6)
                Text(totalCount > 0 ? "共 \(totalCount) 笔 · 平均单笔 \(Formatters.currency(avg.rounded(2)))" : "")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardStyle()
    }
}
