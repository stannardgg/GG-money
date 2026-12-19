import Foundation

/// 预算核心计算：实时剩余预算、状态预警与燃尽图。
enum BudgetService {

    /// 同一个月可能存在多条记录（CloudKit 双端离线同时创建），按 updatedAt 取最新并去重。
    static func canonicalBudget(for monthKey: String, in budgets: [MonthlyBudget]) -> MonthlyBudget? {
        budgets.filter { $0.monthKey == monthKey }
            .max(by: { $0.updatedAt < $1.updatedAt })
    }

    static func status(forTotalLimit limit: Decimal, spent: Decimal) -> BudgetStatus {
        if limit <= 0 {
            return spent > 0 ? .over : .unset
        }
        let remaining = limit - spent
        if remaining < 0 { return .over }
        let ratio = remaining.doubleValue / limit.doubleValue
        if ratio > 0.30 { return .healthy }
        if ratio >= 0.10 { return .warning }
        return .danger
    }

    /// 本月自然月区间
    static func expenses(inMonth monthKey: String, from expenses: [Expense]) -> [Expense] {
        let interval = DateHelpers.monthInterval(forMonthKey: monthKey)
        return expenses.filter { $0.occurredAt >= interval.start && $0.occurredAt < interval.end }
    }

    static func countedExpenses(inMonth monthKey: String, from expenses: [Expense]) -> [Expense] {
        BudgetService.expenses(inMonth: monthKey, from: expenses).filter { $0.countsTowardBudget }
    }

    static func totalSpent(inMonth monthKey: String, from expenses: [Expense]) -> Decimal {
        BudgetService.countedExpenses(inMonth: monthKey, from: expenses)
            .reduce(Decimal.zero) { $0 + $1.amount }
            .rounded(2)
    }

    // MARK: - 月度总览

    static func summary(
        monthKey: String,
        budgets: [MonthlyBudget],
        expenses: [Expense],
        categories: [Category],
        now: Date = Date()
    ) -> BudgetSummary {
        let cal = DateHelpers.calendar
        let interval = DateHelpers.monthInterval(forMonthKey: monthKey)
        let monthExpenses = BudgetService.expenses(inMonth: monthKey, from: expenses)
        let counted = monthExpenses.filter { $0.countsTowardBudget }

        let spent = counted.reduce(Decimal.zero) { $0 + $1.amount }.rounded(2)
        let canonical = canonicalBudget(for: monthKey, in: budgets)
        let totalLimit = (canonical?.totalLimit ?? 0).rounded(2)
        let remaining = (totalLimit - spent).rounded(2)

        let daysInMonth = DateHelpers.daysInCycle(forMonthKey: monthKey)
        let todayStart = DateHelpers.startOfDay(for: now)
        let daysPassed: Int
        let daysLeft: Int
        if todayStart < interval.start {
            daysPassed = 0
            daysLeft = daysInMonth
        } else if todayStart >= interval.end {
            daysPassed = daysInMonth
            daysLeft = 0
        } else {
            let elapsed = max(cal.dateComponents([.day], from: interval.start, to: todayStart).day ?? 0, 0)
            daysPassed = elapsed
            daysLeft = max(daysInMonth - elapsed, 1)
        }

        var todaySpent = Decimal.zero
        var weekSpent = Decimal.zero
        let weekInterval = DateHelpers.calendar.dateInterval(of: .weekOfYear, for: now)
        for expense in counted {
            if cal.isDate(expense.occurredAt, inSameDayAs: now) {
                todaySpent += expense.amount
            }
            if let weekInterval, expense.occurredAt >= weekInterval.start, expense.occurredAt < weekInterval.end {
                weekSpent += expense.amount
            }
        }

        return BudgetSummary(
            monthKey: monthKey,
            totalLimit: totalLimit,
            spent: spent,
            remaining: remaining,
            todaySpent: todaySpent.rounded(2),
            weekSpent: weekSpent.rounded(2),
            daysLeft: daysLeft,
            daysInMonth: daysInMonth,
            daysPassed: daysPassed,
            countedExpenseCount: counted.count,
            status: status(forTotalLimit: totalLimit, spent: spent)
        )
    }

    static let uncategorizedIDString = "00000000-0000-0000-0000-0000000000FF"

    // MARK: - 分类消费构成（占比）

    static func categorySpending(
        monthKey: String,
        categories: [Category],
        expenses: [Expense]
    ) -> (total: Decimal, items: [CategorySpending]) {
        let counted = BudgetService.countedExpenses(inMonth: monthKey, from: expenses)
        let totalSpent = counted.reduce(Decimal.zero) { $0 + $1.amount }.rounded(2)

        var amountByCategory: [UUID: Decimal] = [:]
        var countByCategory: [UUID: Int] = [:]
        var uncategorizedAmount = Decimal.zero
        var uncategorizedCount = 0
        for expense in counted {
            if let category = expense.category {
                amountByCategory[category.id, default: 0] += expense.amount
                countByCategory[category.id, default: 0] += 1
            } else {
                uncategorizedAmount += expense.amount
                uncategorizedCount += 1
            }
        }

        var items: [CategorySpending] = []
        for category in categories {
            let amount = (amountByCategory[category.id] ?? 0).rounded(2)
            let count = countByCategory[category.id] ?? 0
            guard amount > 0 else { continue }
            let share = totalSpent > 0 ? amount.doubleValue / totalSpent.doubleValue : 0
            items.append(
                CategorySpending(
                    id: category.id,
                    name: category.name,
                    symbolName: category.symbolName,
                    colorHex: category.colorHex,
                    amount: amount,
                    count: count,
                    share: share,
                    isArchived: category.isArchived
                )
            )
        }
        if uncategorizedCount > 0, let virtualID = UUID(uuidString: uncategorizedIDString) {
            let share = totalSpent > 0 ? uncategorizedAmount.doubleValue / totalSpent.doubleValue : 0
            items.append(
                CategorySpending(
                    id: virtualID,
                    name: "未分类",
                    symbolName: "questionmark.circle.fill",
                    colorHex: "#8E8E93",
                    amount: uncategorizedAmount.rounded(2),
                    count: uncategorizedCount,
                    share: share,
                    isArchived: false
                )
            )
        }
        items.sort { $0.amount > $1.amount }
        return (totalSpent, items)
    }

    // MARK: - 预算燃尽图

    /// 返回当前预算周期每一天的数据点：actual 为当日结束时的累计实际支出（未来日期为 nil）。
    static func burndown(
        monthKey: String,
        budgets: [MonthlyBudget],
        expenses: [Expense],
        now: Date = Date()
    ) -> [BurndownPoint] {
        let interval = DateHelpers.monthInterval(forMonthKey: monthKey)
        let daysInCycle = DateHelpers.daysInCycle(forMonthKey: monthKey)
        let canonical = canonicalBudget(for: monthKey, in: budgets)
        let totalLimit = (canonical?.totalLimit ?? 0).doubleValue

        let cal = DateHelpers.calendar
        var dailySpend: [Int: Double] = [:]
        for expense in BudgetService.countedExpenses(inMonth: monthKey, from: expenses) {
            let offset = cal.dateComponents([.day], from: interval.start, to: DateHelpers.startOfDay(for: expense.occurredAt)).day ?? -1
            if offset >= 0 && offset < daysInCycle {
                dailySpend[offset, default: 0] += expense.amount.doubleValue
            }
        }

        let todayStart = DateHelpers.startOfDay(for: now)
        let lastVisibleOffset: Int
        if todayStart >= interval.end {
            lastVisibleOffset = daysInCycle - 1
        } else if todayStart < interval.start {
            lastVisibleOffset = -1
        } else {
            lastVisibleOffset = min(daysInCycle - 1, cal.dateComponents([.day], from: interval.start, to: todayStart).day ?? 0)
        }

        var points: [BurndownPoint] = []
        var cumulative = 0.0
        for offset in 0..<daysInCycle {
            if offset <= lastVisibleOffset {
                cumulative += dailySpend[offset] ?? 0
            }
            let date = cal.date(byAdding: .day, value: offset, to: interval.start) ?? interval.start
            let day = cal.component(.day, from: date)
            let ideal = totalLimit * Double(offset + 1) / Double(daysInCycle)
            points.append(
                BurndownPoint(
                    id: offset + 1,
                    day: day,
                    date: date,
                    actual: offset <= lastVisibleOffset ? cumulative : nil,
                    ideal: ideal
                )
            )
        }
        return points
    }
}
