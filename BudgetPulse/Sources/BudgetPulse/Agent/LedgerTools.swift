import Foundation

struct ToolExecutionResult {
    let toolName: String
    let json: String
    let card: AgentCard?
    let summary: String
    let isError: Bool

    var title: String { LedgerToolRegistry.toolTitles[toolName] ?? toolName }
}

/// 账本查询工具集：只读查询（自动执行）+ propose_record_expense（仅生成待确认草稿）。
@MainActor
final class LedgerToolRegistry {
    private let repo: LedgerRepository

    init(repo: LedgerRepository) {
        self.repo = repo
    }

    static let toolTitles: [String: String] = [
        "get_budget_status": "查询预算状态",
        "query_expenses": "查询账单明细",
        "get_category_breakdown": "分类消费构成",
        "compare_monthly_spending": "月度环比对比",
        "propose_record_expense": "生成记账草稿"
    ]

    // MARK: - 工具定义（JSON Schema）

    func definitions() -> [LLMToolDefinition] {
        [
            LLMToolDefinition(
                name: "get_budget_status",
                description: "查询指定月份（默认当前月）的月度预算状态：总预算、已支出、剩余预算、已用比例与剩余天数。凡涉及“还剩多少预算/预算进度”等问题都必须调用。",
                parameters: [
                    "type": "object",
                    "properties": [
                        "month": [
                            "type": "string",
                            "description": "月份，格式 YYYY-MM，例如 2026-12；省略则为当前月"
                        ]
                    ]
                ]
            ),
            LLMToolDefinition(
                name: "query_expenses",
                description: "按条件查询账单明细，可按日期范围、分类、关键词、金额区间筛选并排序，返回符合条件的账单列表与合计金额。用于“最近几笔消费/某分类花了什么/最贵的几笔”等问题。",
                parameters: [
                    "type": "object",
                    "properties": [
                        "start_date": ["type": "string", "description": "开始日期（含），格式 YYYY-MM-DD"],
                        "end_date": ["type": "string", "description": "结束日期（含），格式 YYYY-MM-DD"],
                        "category_name": ["type": "string", "description": "分类名称，如 餐饮零食、交通出行、购物娱乐、社交聚餐、数码订阅、其他额外"],
                        "keyword": ["type": "string", "description": "关键词，匹配备注、标签或分类名，如 咖啡、外卖"],
                        "min_amount": ["type": "number", "description": "最低金额（含）"],
                        "max_amount": ["type": "number", "description": "最高金额（含）"],
                        "sort_by": ["type": "string", "enum": ["date_desc", "date_asc", "amount_desc", "amount_asc"], "description": "排序方式，默认 date_desc"],
                        "limit": ["type": "integer", "description": "返回条数上限，默认 20，最大 50"]
                    ]
                ]
            ),
            LLMToolDefinition(
                name: "get_category_breakdown",
                description: "查询指定月份（默认当前月）各分类的消费总额、笔数与占比。用于“哪类花最多/分类占比/各类花销构成”等问题。",
                parameters: [
                    "type": "object",
                    "properties": [
                        "month": ["type": "string", "description": "月份，格式 YYYY-MM；省略则为当前月"]
                    ]
                ]
            ),
            LLMToolDefinition(
                name: "compare_monthly_spending",
                description: "对比两个自然月的额外开支总额（month_b 相对 month_a 的增减额与百分比），并返回变化最大的前 3 个分类。用于“这个月比上个月多花了多少/环比”等问题。",
                parameters: [
                    "type": "object",
                    "properties": [
                        "month_a": ["type": "string", "description": "基准月份，格式 YYYY-MM，例如上个月"],
                        "month_b": ["type": "string", "description": "对比月份，格式 YYYY-MM，例如本月"]
                    ],
                    "required": ["month_a", "month_b"]
                ]
            ),
            LLMToolDefinition(
                name: "propose_record_expense",
                description: "当用户明确要求记一笔账时，生成一份待确认的记账草稿（不会直接写入账本）。必须由用户在界面点击「确认记账」后才会真正入库。",
                parameters: [
                    "type": "object",
                    "properties": [
                        "amount": ["type": "number", "description": "金额（人民币元），必须大于 0"],
                        "category_name": ["type": "string", "description": "分类名称，必须是已有分类之一"],
                        "note": ["type": "string", "description": "备注，如 咖啡、加班打车"],
                        "occurred_at": ["type": "string", "description": "发生日期，格式 YYYY-MM-DD；省略则为今天"]
                    ],
                    "required": ["amount", "category_name"]
                ]
            )
        ]
    }

    // MARK: - 执行入口

    func execute(name: String, argumentsJSON: String) -> ToolExecutionResult {
        let args = Self.parseArguments(argumentsJSON)
        switch name {
        case "get_budget_status":
            return runBudgetStatus(args)
        case "query_expenses":
            return runQueryExpenses(args)
        case "get_category_breakdown":
            return runCategoryBreakdown(args)
        case "compare_monthly_spending":
            return runCompare(args)
        case "propose_record_expense":
            return runPropose(args)
        default:
            return ToolExecutionResult(
                toolName: name,
                json: Self.encodeJSON(["error": "未知工具：\(name)"]),
                card: nil,
                summary: "未知工具",
                isError: true
            )
        }
    }

    // MARK: - get_budget_status

    private func runBudgetStatus(_ args: [String: Any]) -> ToolExecutionResult {
        let now = Date()
        let month = Self.stringArg(args, "month") ?? DateHelpers.monthKey(for: now)
        guard Self.isValidMonthKey(month) else {
            return errorResult(tool: "get_budget_status", message: "月份格式应为 YYYY-MM，例如 2026-12")
        }
        let summary = BudgetService.summary(
            monthKey: month,
            budgets: repo.canonicalBudgets(),
            expenses: repo.allExpenses(),
            categories: repo.allCategories(),
            now: now
        )
        let interval = DateHelpers.monthInterval(forMonthKey: summary.monthKey)
        let cycleEndInclusive = DateHelpers.calendar.date(byAdding: .day, value: -1, to: interval.end) ?? interval.end
        let payload: [String: Any] = [
            "month": summary.monthKey,
            "cycle_start_day": DateHelpers.monthStartDay,
            "cycle_start": DateHelpers.dayString(interval.start),
            "cycle_end": DateHelpers.dayString(cycleEndInclusive),
            "currency": "CNY",
            "total_budget": NSDecimalNumber(decimal: summary.totalLimit),
            "spent": NSDecimalNumber(decimal: summary.spent),
            "remaining": NSDecimalNumber(decimal: summary.remaining),
            "usage_percent": Self.round1(summary.usagePercent),
            "status": summary.status.rawValue,
            "status_label": summary.status.label,
            "days_left": summary.daysLeft,
            "days_in_month": summary.daysInMonth,
            "today_spent": NSDecimalNumber(decimal: summary.todaySpent),
            "week_spent": NSDecimalNumber(decimal: summary.weekSpent),
            "counted_expense_count": summary.countedExpenseCount,
            "note": summary.totalLimit <= 0 ? "该月尚未设置总预算" : ""
        ]
        let cycleLabel = DateHelpers.cycleTitle(month)
        let summaryText: String
        if summary.totalLimit <= 0 {
            summaryText = "\(cycleLabel) 未设置总预算，已支出 \(Formatters.currency(summary.spent))"
        } else if summary.remaining < 0 {
            summaryText = "\(cycleLabel) 已超支 \(Formatters.currency(-summary.remaining))，剩余 \(summary.daysLeft) 天"
        } else {
            summaryText = "\(cycleLabel) 剩余 \(Formatters.currency(summary.remaining))，已用 \(Formatters.percent(summary.usagePercent))"
        }
        return ToolExecutionResult(
            toolName: "get_budget_status",
            json: Self.encodeJSON(payload),
            card: AgentCard(kind: .budgetStatus(summary)),
            summary: summaryText,
            isError: false
        )
    }

    // MARK: - query_expenses

    private func runQueryExpenses(_ args: [String: Any]) -> ToolExecutionResult {
        let all = repo.allExpenses()
        var filtered = all

        if let startString = Self.stringArg(args, "start_date") {
            guard let startDate = DateHelpers.date(fromDayString: startString) else {
                return errorResult(tool: "query_expenses", message: "start_date 格式应为 YYYY-MM-DD")
            }
            filtered = filtered.filter { $0.occurredAt >= DateHelpers.startOfDay(for: startDate) }
        }
        if let endString = Self.stringArg(args, "end_date") {
            guard let endDate = DateHelpers.date(fromDayString: endString) else {
                return errorResult(tool: "query_expenses", message: "end_date 格式应为 YYYY-MM-DD")
            }
            let endExclusive = DateHelpers.calendar.date(byAdding: .day, value: 1, to: DateHelpers.startOfDay(for: endDate)) ?? endDate
            filtered = filtered.filter { $0.occurredAt < endExclusive }
        }
        if let categoryName = Self.stringArg(args, "category_name") {
            filtered = filtered.filter { ($0.category?.name ?? "").localizedCaseInsensitiveContains(categoryName) }
        }
        if let keyword = Self.stringArg(args, "keyword") {
            filtered = filtered.filter { expense in
                expense.note.localizedCaseInsensitiveContains(keyword)
                    || expense.categoryName.localizedCaseInsensitiveContains(keyword)
                    || expense.tags.contains(where: { $0.localizedCaseInsensitiveContains(keyword) })
            }
        }
        if let minAmount = Self.decimalArg(args, "min_amount") {
            filtered = filtered.filter { $0.amount >= minAmount }
        }
        if let maxAmount = Self.decimalArg(args, "max_amount") {
            filtered = filtered.filter { $0.amount <= maxAmount }
        }

        let sortBy = Self.stringArg(args, "sort_by") ?? "date_desc"
        switch sortBy {
        case "date_asc": filtered.sort { $0.occurredAt < $1.occurredAt }
        case "amount_desc": filtered.sort { $0.amount > $1.amount }
        case "amount_asc": filtered.sort { $0.amount < $1.amount }
        default: filtered.sort { $0.occurredAt > $1.occurredAt }
        }

        let limit = min(max(Self.intArg(args, "limit") ?? 20, 1), 50)
        let matchedCount = filtered.count
        let totalMatched = filtered.reduce(Decimal.zero) { $0 + $1.amount }.rounded(2)
        let shown = Array(filtered.prefix(limit))

        let itemsJSON: [[String: Any]] = shown.map { e in
            [
                "id": e.id.uuidString,
                "date": "\(DateHelpers.dayString(e.occurredAt)) \(DateHelpers.timeString(e.occurredAt))",
                "category": e.categoryName,
                "amount": NSDecimalNumber(decimal: e.amount.rounded(2)),
                "note": e.note,
                "tags": e.tags,
                "counts_toward_budget": e.countsTowardBudget
            ]
        }
        let payload: [String: Any] = [
            "matched_count": matchedCount,
            "returned_count": shown.count,
            "has_more": matchedCount > shown.count,
            "total_matched_amount": NSDecimalNumber(decimal: totalMatched),
            "sort_by": sortBy,
            "expenses": itemsJSON
        ]

        let cardItems: [ExpenseCardItem] = shown.map { e in
            ExpenseCardItem(
                id: e.id,
                occurredAt: e.occurredAt,
                categoryName: e.categoryName,
                symbolName: e.symbolName,
                colorHex: e.colorHex,
                amount: e.amount,
                note: e.note,
                tags: e.tags,
                countsTowardBudget: e.countsTowardBudget
            )
        }
        let title = matchedCount == 0 ? "没有符合条件的账单" : "账单明细 · 共 \(matchedCount) 笔"
        let summaryText = matchedCount == 0
            ? "没有找到符合条件的账单"
            : "找到 \(matchedCount) 笔，合计 \(Formatters.currency(totalMatched))，展示前 \(shown.count) 笔"
        return ToolExecutionResult(
            toolName: "query_expenses",
            json: Self.encodeJSON(payload),
            card: AgentCard(kind: .expenseList(title: title, items: cardItems, total: totalMatched, count: matchedCount)),
            summary: summaryText,
            isError: false
        )
    }

    // MARK: - get_category_breakdown

    private func runCategoryBreakdown(_ args: [String: Any]) -> ToolExecutionResult {
        let month = Self.stringArg(args, "month") ?? DateHelpers.monthKey(for: Date())
        guard Self.isValidMonthKey(month) else {
            return errorResult(tool: "get_category_breakdown", message: "月份格式应为 YYYY-MM，例如 2026-12")
        }
        let result = BudgetService.categorySpending(
            monthKey: month,
            categories: repo.allCategories(),
            expenses: repo.allExpenses()
        )
        let items = result.items
        let listJSON: [[String: Any]] = items.map { item in
            [
                "category": item.name,
                "amount": NSDecimalNumber(decimal: item.amount),
                "count": item.count,
                "share_percent": Self.round1(item.share * 100)
            ]
        }
        let payload: [String: Any] = [
            "month": month,
            "total_spent": NSDecimalNumber(decimal: result.total),
            "category_count": items.count,
            "categories": listJSON
        ]
        let top = items.first
        let summaryText: String
        if let top {
            summaryText = "\(DateHelpers.monthTitle(month)) 共 \(items.count) 个分类有支出，最高为\(top.name) \(Formatters.currency(top.amount))（\(Formatters.percent(top.share * 100))）"
        } else {
            summaryText = "\(DateHelpers.monthTitle(month)) 暂无额外开支记录"
        }
        return ToolExecutionResult(
            toolName: "get_category_breakdown",
            json: Self.encodeJSON(payload),
            card: AgentCard(kind: .categoryBreakdown(monthKey: month, total: result.total, items: items)),
            summary: summaryText,
            isError: false
        )
    }

    // MARK: - compare_monthly_spending

    private func runCompare(_ args: [String: Any]) -> ToolExecutionResult {
        let currentKey = DateHelpers.monthKey(for: Date())
        let monthB = Self.stringArg(args, "month_b") ?? currentKey
        let monthA = Self.stringArg(args, "month_a") ?? DateHelpers.shiftMonthKey(monthB, by: -1)
        guard Self.isValidMonthKey(monthA), Self.isValidMonthKey(monthB) else {
            return errorResult(tool: "compare_monthly_spending", message: "month_a 与 month_b 格式应为 YYYY-MM，例如 2026-11")
        }
        let comparison = AnalyticsService.compare(
            monthA: monthA,
            monthB: monthB,
            categories: repo.allCategories(),
            expenses: repo.allExpenses()
        )
        let changesJSON: [[String: Any]] = comparison.topChanges.map { item in
            [
                "category": item.categoryName,
                "amount_a": NSDecimalNumber(decimal: item.amountA),
                "amount_b": NSDecimalNumber(decimal: item.amountB),
                "change": NSDecimalNumber(decimal: item.change)
            ]
        }
        var payload: [String: Any] = [
            "month_a": comparison.monthA,
            "month_b": comparison.monthB,
            "total_a": NSDecimalNumber(decimal: comparison.totalA),
            "total_b": NSDecimalNumber(decimal: comparison.totalB),
            "change_amount": NSDecimalNumber(decimal: comparison.changeAmount),
            "direction": comparison.direction,
            "top_changes": changesJSON
        ]
        payload["change_percent"] = comparison.changePercent.map { NSDecimalNumber(value: Self.round1($0)) } ?? NSNull()

        let percentText = comparison.changePercent.map { Formatters.signedPercent($0) } ?? "上月无支出，无法计算百分比"
        let verb: String
        if comparison.changeAmount > 0 { verb = "增加" } else if comparison.changeAmount < 0 { verb = "减少" } else { verb = "持平" }
        let summaryText = "\(DateHelpers.shortMonthTitle(comparison.monthB))较\(DateHelpers.shortMonthTitle(comparison.monthA))\(verb) \(Formatters.currency(abs(comparison.changeAmount)))（\(percentText)）"
        return ToolExecutionResult(
            toolName: "compare_monthly_spending",
            json: Self.encodeJSON(payload),
            card: AgentCard(kind: .monthlyComparison(comparison)),
            summary: summaryText,
            isError: false
        )
    }

    // MARK: - propose_record_expense

    private func runPropose(_ args: [String: Any]) -> ToolExecutionResult {
        guard let amount = Self.decimalArg(args, "amount"), amount > 0 else {
            return errorResult(tool: "propose_record_expense", message: "amount 必须为大于 0 的数字")
        }
        let categoryInput = Self.stringArg(args, "category_name") ?? ""
        let categories = repo.activeCategories()
        let category = categories.first(where: { $0.name == categoryInput })
            ?? categories.first(where: { $0.name.localizedCaseInsensitiveContains(categoryInput) || categoryInput.localizedCaseInsensitiveContains($0.name) })
            ?? categories.first(where: { Category.builtinAliases(for: $0.name).contains(where: { $0.localizedCaseInsensitiveContains(categoryInput) || categoryInput.localizedCaseInsensitiveContains($0) }) && !categoryInput.isEmpty })
        guard let category else {
            let available = categories.map(\.name)
            let payload: [String: Any] = [
                "error": "未找到分类「\(categoryInput)」",
                "available_categories": available,
                "hint": "请从可用分类中选择一个重新调用 propose_record_expense"
            ]
            return ToolExecutionResult(
                toolName: "propose_record_expense",
                json: Self.encodeJSON(payload),
                card: nil,
                summary: "未找到分类「\(categoryInput)」",
                isError: true
            )
        }

        let now = Date()
        var occurredAt = now
        if let dayString = Self.stringArg(args, "occurred_at"), let day = DateHelpers.date(fromDayString: dayString) {
            let cal = DateHelpers.calendar
            let timeComps = cal.dateComponents([.hour, .minute], from: now)
            occurredAt = cal.date(bySettingHour: timeComps.hour ?? 12, minute: timeComps.minute ?? 0, second: 0, of: day) ?? day
        }
        let note = Self.stringArg(args, "note") ?? ""
        let draft = ExpenseDraft(
            id: UUID(),
            amount: amount.rounded(2),
            categoryName: category.name,
            note: note,
            occurredAt: occurredAt
        )
        let payload: [String: Any] = [
            "status": "pending_confirmation",
            "draft": [
                "amount": NSDecimalNumber(decimal: draft.amount),
                "category": draft.categoryName,
                "note": draft.note,
                "occurred_at": DateHelpers.dayString(draft.occurredAt)
            ],
            "message": "已生成记账草稿，尚未写入账本；需要用户在界面点击「确认记账」后才会入库。"
        ]
        return ToolExecutionResult(
            toolName: "propose_record_expense",
            json: Self.encodeJSON(payload),
            card: AgentCard(kind: .proposal(draft)),
            summary: "待确认：\(draft.categoryName) \(Formatters.currency(draft.amount))",
            isError: false
        )
    }

    // MARK: - Helpers

    private func errorResult(tool: String, message: String) -> ToolExecutionResult {
        ToolExecutionResult(
            toolName: tool,
            json: Self.encodeJSON(["error": message]),
            card: nil,
            summary: message,
            isError: true
        )
    }

    static func parseArguments(_ json: String) -> [String: Any] {
        let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [:] }
        if let data = trimmed.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return obj
        }
        // 容错：部分模型会在 JSON 外包一层 ```json ... ```
        if let start = trimmed.firstIndex(of: "{"), let end = trimmed.lastIndex(of: "}"), start < end {
            let candidate = String(trimmed[start...end])
            if let data = candidate.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                return obj
            }
        }
        return [:]
    }

    static func encodeJSON(_ object: [String: Any]) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    static func stringArg(_ args: [String: Any], _ key: String) -> String? {
        guard let raw = args[key] else { return nil }
        if let s = raw as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty || t.lowercased() == "null" ? nil : t
        }
        if let n = raw as? NSNumber { return n.stringValue }
        return nil
    }

    static func decimalArg(_ args: [String: Any], _ key: String) -> Decimal? {
        guard let raw = args[key] else { return nil }
        if let n = raw as? NSNumber {
            return Decimal(string: n.stringValue, locale: Locale(identifier: "en_US_POSIX"))
        }
        if let s = raw as? String {
            let cleaned = s.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "¥", with: "").trimmingCharacters(in: .whitespaces)
            return Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX"))
        }
        return nil
    }

    static func intArg(_ args: [String: Any], _ key: String) -> Int? {
        guard let raw = args[key] else { return nil }
        if let n = raw as? NSNumber { return n.intValue }
        if let s = raw as? String { return Int(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    static func round1(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }

    static func isValidMonthKey(_ key: String) -> Bool {
        let parts = key.split(separator: "-")
        guard parts.count == 2, parts[0].count == 4, parts[1].count == 2,
              let month = Int(parts[1]), (1...12).contains(month), Int(parts[0]) != nil else {
            return false
        }
        return true
    }
}
