import Foundation
import CoreData

/// 额外开支分类（预置：餐饮零食、交通出行、购物娱乐、社交聚餐、数码订阅、其他额外）。
/// 模型遵循 CloudKit 兼容约束：金额使用 Decimal（NSDecimalNumber）、无唯一约束、关系均为可选、属性均可空。
@objc(BPCategory)
final class Category: NSManagedObject {
    @NSManaged var uuid: UUID
    @NSManaged var name: String
    @NSManaged var symbolName: String
    @NSManaged var colorHex: String
    @NSManaged var sortOrder: Int
    @NSManaged var isArchived: Bool
    /// 最近一次本地修改时间（用于云同步冲突比较；旧数据迁移后可能为空）
    @NSManaged var updatedAt: Date?
    @NSManaged var expensesSet: NSSet?
}

extension Category: Identifiable {}

extension Category {
    var id: UUID { uuid }

    /// 该分类下的全部历史账单（包括归档前产生的）
    var expenses: [Expense] {
        (expensesSet?.allObjects as? [Expense]) ?? []
    }

    @discardableResult
    static func create(
        in context: NSManagedObjectContext,
        name: String,
        symbolName: String,
        colorHex: String,
        sortOrder: Int
    ) -> Category {
        let object = NSEntityDescription.insertNewObject(forEntityName: "Category", into: context) as! Category
        object.uuid = UUID()
        object.name = name
        object.symbolName = symbolName
        object.colorHex = colorHex
        object.sortOrder = sortOrder
        object.isArchived = false
        object.updatedAt = Date()
        object.expensesSet = NSSet()
        return object
    }

    /// 内置关键词别名，用于快捷自然语言解析（如「咖啡 32」「打车 45」）。
    static func builtinAliases(for name: String) -> [String] {
        switch name {
        case "餐饮零食":
            return ["餐饮零食", "餐饮", "零食", "外卖", "吃饭", "早饭", "早餐", "午饭", "午餐", "晚饭", "晚餐", "夜宵", "咖啡", "奶茶", "喝的", "小吃", "水果"]
        case "交通出行":
            return ["交通出行", "交通", "打车", "滴滴", "地铁", "公交", "高铁", "火车", "机票", "加油", "停车", "过路费", "共享单车"]
        case "购物娱乐":
            return ["购物娱乐", "购物", "娱乐", "淘宝", "京东", "拼多多", "衣服", "电影", "游戏", "演唱会", "门票", "数码", "家电"]
        case "社交聚餐":
            return ["社交聚餐", "聚餐", "社交", "请客", "朋友", "火锅", "烧烤", "聚会", "约会", "团建"]
        case "数码订阅":
            return ["数码订阅", "订阅", "会员", "软件", "iCloud", "App Store", "配件", "充电器", "耳机", "云服务", "续费"]
        case "其他额外":
            return ["其他额外", "其他", "其它", "杂项", "意外", "临时"]
        default:
            return [name]
        }
    }
}
