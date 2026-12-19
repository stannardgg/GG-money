import Foundation
import CoreData

/// 自然月额外总预算。monthKey 格式 "YYYY-MM"，每月 1 号 00:00 自动切换到新月份。
@objc(BPMonthlyBudget)
final class MonthlyBudget: NSManagedObject {
    @NSManaged var uuid: UUID
    @NSManaged var monthKey: String
    @NSManaged var totalLimitNumber: NSDecimalNumber?
    @NSManaged var updatedAt: Date
    /// 分类子预算（JSON：{"分类小写UUID": 分}），来自 Web 端并原样回传，避免本地修改总预算时覆盖掉云端分类子预算
    @NSManaged var categoryLimitsRaw: String?
}

extension MonthlyBudget: Identifiable {}

extension MonthlyBudget {
    var id: UUID { uuid }

    var totalLimit: Decimal {
        get { (totalLimitNumber ?? .zero).decimalValue }
        set { totalLimitNumber = NSDecimalNumber(decimal: newValue) }
    }

    /// 分类子预算（key 为小写分类 UUID，value 为分）
    var categoryLimits: [String: Int64] {
        get {
            guard let raw = categoryLimitsRaw, let data = raw.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([String: Int64].self, from: data) else {
                return [:]
            }
            return decoded
        }
        set {
            let cleaned = newValue.filter { $0.value > 0 }
            if cleaned.isEmpty {
                categoryLimitsRaw = nil
            } else {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                if let data = try? encoder.encode(cleaned), let text = String(data: data, encoding: .utf8) {
                    categoryLimitsRaw = text
                }
            }
        }
    }

    @discardableResult
    static func create(in context: NSManagedObjectContext, monthKey: String, totalLimit: Decimal, updatedAt: Date) -> MonthlyBudget {
        let object = NSEntityDescription.insertNewObject(forEntityName: "MonthlyBudget", into: context) as! MonthlyBudget
        object.uuid = UUID()
        object.monthKey = monthKey
        object.totalLimit = totalLimit
        object.updatedAt = updatedAt
        return object
    }
}
