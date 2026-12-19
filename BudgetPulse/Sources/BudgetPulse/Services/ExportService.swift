import Foundation

/// 数据导出：CSV（带 UTF-8 BOM，Excel 可直接打开）与 JSON（完整备份，可恢复）。
enum ExportService {

    // MARK: - CSV

    static func csvString(expenses: [Expense]) -> String {
        var lines: [String] = ["日期,时间,分类,金额,备注,标签,计入预算"]
        let sorted = expenses.sorted { $0.occurredAt < $1.occurredAt }
        for e in sorted {
            let fields: [String] = [
                DateHelpers.dayString(e.occurredAt),
                DateHelpers.timeString(e.occurredAt),
                e.categoryName,
                NSDecimalNumber(decimal: e.amount.rounded(2)).stringValue,
                e.note,
                e.tags.map { "#\($0)" }.joined(separator: " "),
                e.countsTowardBudget ? "是" : "否"
            ]
            lines.append(fields.map(escapeCSV).joined(separator: ","))
        }
        return lines.joined(separator: "\r\n")
    }

    static func writeCSV(expenses: [Expense], to url: URL) throws {
        var data = Data([0xEF, 0xBB, 0xBF]) // UTF-8 BOM
        data.append(Data(csvString(expenses: expenses).utf8))
        try data.write(to: url, options: .atomic)
    }

    private static func escapeCSV(_ field: String) -> String {
        if field.contains(",") || field.contains("\"") || field.contains("\n") || field.contains("\r") {
            return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return field
    }

    // MARK: - JSON 完整备份

    static func jsonData(expenses: [Expense], budgets: [MonthlyBudget]) throws -> Data {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        var expenseDicts: [[String: Any]] = []
        for e in expenses.sorted(by: { $0.occurredAt < $1.occurredAt }) {
            expenseDicts.append([
                "id": e.id.uuidString,
                "amount": NSDecimalNumber(decimal: e.amount.rounded(2)).stringValue,
                "occurred_at": iso.string(from: e.occurredAt),
                "category": e.categoryName,
                "note": e.note,
                "tags": e.tags,
                "counts_toward_budget": e.countsTowardBudget,
                "created_at": iso.string(from: e.createdAt)
            ])
        }

        var budgetDicts: [[String: Any]] = []
        for b in budgets.sorted(by: { $0.monthKey < $1.monthKey }) {
            budgetDicts.append([
                "month": b.monthKey,
                "total_limit": NSDecimalNumber(decimal: b.totalLimit.rounded(2)).stringValue,
                "updated_at": iso.string(from: b.updatedAt)
            ])
        }

        let root: [String: Any] = [
            "app": "BudgetPulse",
            "version": 1,
            "currency": "CNY",
            "exported_at": iso.string(from: Date()),
            "expense_count": expenseDicts.count,
            "expenses": expenseDicts,
            "budgets": budgetDicts
        ]
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    /// 解析 JSON 备份
    struct BackupPayload {
        struct ExpenseItem {
            let amount: Decimal
            let occurredAt: Date
            let categoryName: String
            let note: String
            let tags: [String]
            let countsTowardBudget: Bool
        }
        struct BudgetItem {
            let monthKey: String
            let totalLimit: Decimal
        }
        let expenses: [ExpenseItem]
        let budgets: [BudgetItem]
    }

    static func parseBackup(_ data: Data) throws -> BackupPayload {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawExpenses = root["expenses"] as? [[String: Any]] else {
            throw NSError(domain: "BudgetPulse.Export", code: 1, userInfo: [NSLocalizedDescriptionKey: "备份文件格式不正确：缺少 expenses 字段"])
        }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        var items: [BackupPayload.ExpenseItem] = []
        for dict in rawExpenses {
            let amountString = (dict["amount"] as? String) ?? String(describing: dict["amount"] ?? "0")
            let amount = Decimal(string: amountString, locale: Locale(identifier: "en_US_POSIX")) ?? 0
            guard amount > 0 else { continue }
            let dateString = dict["occurred_at"] as? String ?? ""
            let date = iso.date(from: dateString) ?? Date()
            items.append(
                .init(
                    amount: amount.rounded(2),
                    occurredAt: date,
                    categoryName: dict["category"] as? String ?? "",
                    note: dict["note"] as? String ?? "",
                    tags: dict["tags"] as? [String] ?? [],
                    countsTowardBudget: dict["counts_toward_budget"] as? Bool ?? true
                )
            )
        }

        var budgets: [BackupPayload.BudgetItem] = []
        for dict in root["budgets"] as? [[String: Any]] ?? [] {
            guard let monthKey = dict["month"] as? String, monthKey.count == 7 else { continue }
            let limitString = (dict["total_limit"] as? String) ?? "0"
            let limit = Decimal(string: limitString, locale: Locale(identifier: "en_US_POSIX")) ?? 0
            budgets.append(.init(monthKey: monthKey, totalLimit: limit))
        }
        return BackupPayload(expenses: items, budgets: budgets)
    }
}
