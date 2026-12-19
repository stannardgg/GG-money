import Foundation
import CoreData

/// 一笔额外开支。金额使用 Decimal（Core Data Decimal → NSDecimalNumber）精确存储，避免浮点误差。
@objc(BPExpense)
final class Expense: NSManagedObject {
    @NSManaged var uuid: UUID
    @NSManaged var amountNumber: NSDecimalNumber?
    @NSManaged var occurredAt: Date
    @NSManaged var note: String
    /// 标签以 Unit Separator (\u{1F}) 连接后存储为字符串，兼容 CloudKit（不使用 Transformable）
    @NSManaged var tagsRaw: String
    @NSManaged var countsTowardBudget: Bool
    @NSManaged var createdAt: Date
    /// 最近一次本地修改时间（用于云同步冲突比较；旧数据迁移后可能为空）
    @NSManaged var updatedAt: Date?
    @NSManaged var category: Category?
}

extension Expense: Identifiable {}

extension Expense {
    var id: UUID { uuid }

    var amount: Decimal {
        get { (amountNumber ?? .zero).decimalValue }
        set { amountNumber = NSDecimalNumber(decimal: newValue) }
    }

    var tags: [String] {
        get {
            guard !tagsRaw.isEmpty else { return [] }
            return tagsRaw.components(separatedBy: "\u{1F}").filter { !$0.isEmpty }
        }
        set {
            tagsRaw = newValue.map { $0.replacingOccurrences(of: "\u{1F}", with: "") }.filter { !$0.isEmpty }.joined(separator: "\u{1F}")
        }
    }

    var categoryName: String { category?.name ?? "未分类" }
    var symbolName: String { category?.symbolName ?? "questionmark.circle.fill" }
    var colorHex: String { category?.colorHex ?? "#8E8E93" }

    @discardableResult
    static func create(
        in context: NSManagedObjectContext,
        amount: Decimal,
        category: Category?,
        occurredAt: Date,
        note: String,
        tags: [String],
        countsTowardBudget: Bool
    ) -> Expense {
        let object = NSEntityDescription.insertNewObject(forEntityName: "Expense", into: context) as! Expense
        object.uuid = UUID()
        object.amount = amount
        object.occurredAt = occurredAt
        object.note = note
        object.tags = tags
        object.countsTowardBudget = countsTowardBudget
        object.createdAt = Date()
        object.updatedAt = Date()
        object.category = category
        return object
    }
}
