import Foundation

/// 统计分析聚合：时间范围筛选、日/周/月柱状分桶、近 6 月趋势、大额排行与月度对比。
enum AnalyticsService {

    // MARK: - 时间范围

    static func rangeStart(for range: SpendingRange, now: Date) -> Date {
        let cal = DateHelpers.calendar
        let currentKey = DateHelpers.monthKey(for: now)
        let monthStart = DateHelpers.monthInterval(forMonthKey: currentKey).start
        switch range {
        case .month:
            return monthStart
        case .threeMonths:
            let threeBackKey = DateHelpers.shiftMonthKey(currentKey, by: -2)
            return DateHelpers.monthInterval(forMonthKey: threeBackKey).start
        case .year:
            let year = cal.component(.year, from: now)
            var comps = DateComponents()
            comps.year = year
            comps.month = 1
            comps.day = 1
            return cal.date(from: comps) ?? monthStart
        }
    }

    static func rangeEnd(for range: SpendingRange, now: Date) -> Date {
        let cal = DateHelpers.calendar
        switch range {
        case .month:
            let interval = DateHelpers.monthInterval(forMonthKey: DateHelpers.monthKey(for: now))
            return min(interval.end, cal.date(byAdding: .day, value: 1, to: DateHelpers.startOfDay(for: now)) ?? now)
        case .threeMonths, .year:
            return cal.date(byAdding: .day, value: 1, to: DateHelpers.startOfDay(for: now)) ?? now
        }
    }

    static func expenses(in range: SpendingRange, expenses: [Expense], now: Date) -> [Expense] {
        let start = rangeStart(for: range, now: now)
        let end = rangeEnd(for: range, now: now)
        return expenses.filter { $0.countsTowardBudget && $0.occurredAt >= start && $0.occurredAt < end }
    }

    // MARK: - 收支构成

    static func categoryBreakdown(in range: SpendingRange, expenses: [Expense], categories: [Category], now: Date) -> [CategorySpending] {
        let filtered = AnalyticsService.expenses(in: range, expenses: expenses, now: now)
        let total = filtered.reduce(Decimal.zero) { $0 + $1.amount }
        var amountByCategory: [UUID: Decimal] = [:]
        var countByCategory: [UUID: Int] = [:]
        var uncategorized = Decimal.zero
        var uncategorizedCount = 0
        for expense in filtered {
            if let category = expense.category {
                amountByCategory[category.id, default: 0] += expense.amount
                countByCategory[category.id, default: 0] += 1
            } else {
                uncategorized += expense.amount
                uncategorizedCount += 1
            }
        }
        var items: [CategorySpending] = []
        for category in categories {
            let amount = (amountByCategory[category.id] ?? 0).rounded(2)
            guard amount > 0 else { continue }
            let count = countByCategory[category.id] ?? 0
            items.append(
                CategorySpending(
                    id: category.id,
                    name: category.name,
                    symbolName: category.symbolName,
                    colorHex: category.colorHex,
                    amount: amount,
                    count: count,
                    share: total > 0 ? amount.doubleValue / total.doubleValue : 0,
                    isArchived: category.isArchived
                )
            )
        }
        if uncategorizedCount > 0, let virtualID = UUID(uuidString: BudgetService.uncategorizedIDString) {
            items.append(
                CategorySpending(
                    id: virtualID,
                    name: "未分类",
                    symbolName: "questionmark.circle.fill",
                    colorHex: "#8E8E93",
                    amount: uncategorized.rounded(2),
                    count: uncategorizedCount,
                    share: total > 0 ? uncategorized.doubleValue / total.doubleValue : 0,
                    isArchived: false
                )
            )
        }
        items.sort { $0.amount > $1.amount }
        return items
    }

    // MARK: - 时间分桶柱状图（本月按日 / 近3月按周 / 全年按月）

    static func buckets(for range: SpendingRange, expenses: [Expense], now: Date) -> [TimeBucket] {
        let cal = DateHelpers.calendar
        let filtered = AnalyticsService.expenses(in: range, expenses: expenses, now: now)

        switch range {
        case .month:
            let key = DateHelpers.monthKey(for: now)
            let interval = DateHelpers.monthInterval(forMonthKey: key)
            let days = DateHelpers.daysInCycle(forMonthKey: key)
            let todayStart = DateHelpers.startOfDay(for: now)
            let lastOffset: Int
            if todayStart < interval.end {
                lastOffset = max(min(cal.dateComponents([.day], from: interval.start, to: todayStart).day ?? 0, days - 1), 0)
            } else {
                lastOffset = max(days - 1, 0)
            }
            var daily: [Int: (Decimal, Int)] = [:]
            for e in filtered {
                let offset = cal.dateComponents([.day], from: interval.start, to: DateHelpers.startOfDay(for: e.occurredAt)).day ?? -1
                guard offset >= 0 && offset <= lastOffset else { continue }
                var entry = daily[offset] ?? (.zero, 0)
                entry.0 += e.amount
                entry.1 += 1
                daily[offset] = entry
            }
            return (0...lastOffset).map { offset in
                let date = cal.date(byAdding: .day, value: offset, to: interval.start) ?? interval.start
                let entry = daily[offset] ?? (.zero, 0)
                let dayNum = cal.component(.day, from: date)
                return TimeBucket(
                    id: "d-\(offset)",
                    start: date,
                    label: "\(dayNum)",
                    amount: entry.0.doubleValue,
                    count: entry.1,
                    isWeekend: DateHelpers.isWeekend(date)
                )
            }

        case .threeMonths:
            let start = DateHelpers.startOfWeek(for: rangeStart(for: .threeMonths, now: now))
            let end = rangeEnd(for: .threeMonths, now: now)
            var buckets: [TimeBucket] = []
            var cursor = start
            var safety = 0
            while cursor < end && safety < 40 {
                safety += 1
                guard let weekEnd = cal.date(byAdding: .day, value: 7, to: cursor) else { break }
                let inWeek = filtered.filter { $0.occurredAt >= cursor && $0.occurredAt < weekEnd }
                let amount = inWeek.reduce(Decimal.zero) { $0 + $1.amount }.doubleValue
                let c = cal.dateComponents([.month, .day], from: cursor)
                buckets.append(
                    TimeBucket(
                        id: "w-\(DateHelpers.dayString(cursor))",
                        start: cursor,
                        label: "\(c.month ?? 1)/\(c.day ?? 1)",
                        amount: amount,
                        count: inWeek.count,
                        isWeekend: false
                    )
                )
                cursor = weekEnd
            }
            return buckets

        case .year:
            let year = cal.component(.year, from: now)
            var buckets: [TimeBucket] = []
            for month in 1...12 {
                var comps = DateComponents()
                comps.year = year
                comps.month = month
                comps.day = 1
                let start = cal.date(from: comps) ?? now
                guard let end = cal.date(byAdding: .month, value: 1, to: start) else { continue }
                let inMonth = filtered.filter { $0.occurredAt >= start && $0.occurredAt < end }
                let amount = inMonth.reduce(Decimal.zero) { $0 + $1.amount }.doubleValue
                buckets.append(
                    TimeBucket(
                        id: "m-\(month)",
                        start: start,
                        label: "\(month)月",
                        amount: amount,
                        count: inMonth.count,
                        isWeekend: false
                    )
                )
            }
            return buckets
        }
    }

    // MARK: - 近 6 个月趋势（含预算上限对比）

    static func monthlyTrend(months: Int = 6, budgets: [MonthlyBudget], expenses: [Expense], now: Date) -> [MonthTrendPoint] {
        let currentKey = DateHelpers.monthKey(for: now)
        var points: [MonthTrendPoint] = []
        for offset in stride(from: -(months - 1), through: 0, by: 1) {
            let key = DateHelpers.shiftMonthKey(currentKey, by: offset)
            let spent = BudgetService.totalSpent(inMonth: key, from: expenses)
            let budget = BudgetService.canonicalBudget(for: key, in: budgets)?.totalLimit
            let limit = (budget ?? 0) > 0 ? budget : nil
            let rate: Double? = {
                guard let limit, limit > 0 else { return nil }
                return spent.doubleValue / limit.doubleValue * 100
            }()
            points.append(
                MonthTrendPoint(
                    id: key,
                    monthKey: key,
                    label: DateHelpers.shortCycleTitle(key),
                    spent: spent.doubleValue,
                    limit: limit?.doubleValue,
                    achievementRate: rate,
                    isCurrentMonth: key == currentKey,
                    isOverBudget: {
                        guard let limit, limit > 0 else { return false }
                        return spent > limit
                    }()
                )
            )
        }
        return points
    }

    // MARK: - 大额开支 Top N

    static func topExpenses(in range: SpendingRange, expenses: [Expense], now: Date, limit: Int = 5) -> [Expense] {
        AnalyticsService.expenses(in: range, expenses: expenses, now: now)
            .sorted { $0.amount > $1.amount }
            .prefix(limit)
            .map { $0 }
    }

    // MARK: - 月度对比

    static func compare(monthA: String, monthB: String, categories: [Category], expenses: [Expense]) -> MonthComparison {
        let totalA = BudgetService.totalSpent(inMonth: monthA, from: expenses)
        let totalB = BudgetService.totalSpent(inMonth: monthB, from: expenses)
        let change = (totalB - totalA).rounded(2)
        let percent: Double? = totalA > 0 ? change.doubleValue / totalA.doubleValue * 100 : nil

        let breakdownA = BudgetService.categorySpending(monthKey: monthA, categories: categories, expenses: expenses).items
        let breakdownB = BudgetService.categorySpending(monthKey: monthB, categories: categories, expenses: expenses).items
        var names = Set(breakdownA.map(\.name)).union(breakdownB.map(\.name))
        var changes: [MonthComparison.CategoryChange] = []
        for name in names {
            let a = breakdownA.first(where: { $0.name == name })?.amount ?? 0
            let b = breakdownB.first(where: { $0.name == name })?.amount ?? 0
            let diff = (b - a).rounded(2)
            if diff != 0 {
                changes.append(.init(id: name, categoryName: name, amountA: a, amountB: b, change: diff))
            }
        }
        names.removeAll()
        changes.sort { abs($0.change.doubleValue) > abs($1.change.doubleValue) }
        let direction: String
        if change > 0 { direction = "up" } else if change < 0 { direction = "down" } else { direction = "flat" }
        return MonthComparison(
            monthA: monthA,
            monthB: monthB,
            totalA: totalA,
            totalB: totalB,
            changeAmount: change,
            changePercent: percent,
            topChanges: Array(changes.prefix(3)),
            direction: direction
        )
    }
}
