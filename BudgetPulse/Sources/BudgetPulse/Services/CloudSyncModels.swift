import Foundation

/// 云端账本数据模型（与 WorkBuddy 云服务 PostgreSQL 表 bp_categories / bp_expenses / bp_budgets 一一对应）。
/// 金额单位统一为整数「分」，ID 统一为小写 UUID 字符串，时间统一为毫秒精度。

// MARK: - 时间解析 / 格式化

enum CloudDate {
    private static let withFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let withoutFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    /// 解析云端返回的 timestamptz（如 `2026-12-16T19:06:56.719693+08:00`、`2026-12-16T10:15:30.123Z`）。
    static func parse(_ raw: String) -> Date? {
        if let date = withFraction.date(from: raw) { return date }
        if let date = withoutFraction.date(from: raw) { return date }
        return nil
    }

    /// 上传时统一输出 UTC 毫秒精度 ISO8601（如 `2026-12-16T10:15:30.123Z`）。
    static func format(_ date: Date) -> String {
        withFraction.string(from: date)
    }

    /// 时间比较容差：云端存储为毫秒精度，本地 Date 为亚毫秒精度，比较时允许 2ms 误差。
    static let tolerance: TimeInterval = 0.002

    static func nearlyEqual(_ lhs: Date, _ rhs: Date) -> Bool {
        abs(lhs.timeIntervalSince(rhs)) < tolerance
    }
}

// MARK: - 分类

struct CloudCategory: Codable, Equatable {
    var id: String
    var name: String
    var icon: String
    var colorHex: String
    var sortOrder: Int
    var isArchived: Bool
    var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case id, name, icon
        case colorHex = "color_hex"
        case sortOrder = "sort_order"
        case isArchived = "is_archived"
        case updatedAt = "updated_at"
    }

    init(id: String, name: String, icon: String, colorHex: String, sortOrder: Int, isArchived: Bool, updatedAt: Date) {
        self.id = id
        self.name = name
        self.icon = icon
        self.colorHex = colorHex
        self.sortOrder = sortOrder
        self.isArchived = isArchived
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id).lowercased()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        icon = try container.decodeIfPresent(String.self, forKey: .icon) ?? "other"
        colorHex = try container.decodeIfPresent(String.self, forKey: .colorHex) ?? "#8E8E93"
        sortOrder = try container.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        isArchived = try container.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
        if let raw = try container.decodeIfPresent(String.self, forKey: .updatedAt), let date = CloudDate.parse(raw) {
            updatedAt = date
        } else {
            updatedAt = Date(timeIntervalSince1970: 0)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(icon, forKey: .icon)
        try container.encode(colorHex, forKey: .colorHex)
        try container.encode(sortOrder, forKey: .sortOrder)
        try container.encode(isArchived, forKey: .isArchived)
        try container.encode(CloudDate.format(updatedAt), forKey: .updatedAt)
    }

    /// 内容等价（忽略 updatedAt，用于判断「是否发生实质变更」）。
    func sameContent(as other: CloudCategory) -> Bool {
        name == other.name && icon == other.icon && colorHex == other.colorHex
            && sortOrder == other.sortOrder && isArchived == other.isArchived
    }
}

// MARK: - 账单

struct CloudExpense: Codable, Equatable {
    var id: String
    var amountCents: Int64
    var categoryId: String?
    var occurredAt: Date
    var note: String
    var tags: [String]
    var countsTowardBudget: Bool
    var createdAt: Date
    var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case id, note, tags
        case amountCents = "amount_cents"
        case categoryId = "category_id"
        case occurredAt = "occurred_at"
        case countsTowardBudget = "counts_toward_budget"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    init(id: String, amountCents: Int64, categoryId: String?, occurredAt: Date, note: String, tags: [String], countsTowardBudget: Bool, createdAt: Date, updatedAt: Date) {
        self.id = id
        self.amountCents = amountCents
        self.categoryId = categoryId
        self.occurredAt = occurredAt
        self.note = note
        self.tags = tags
        self.countsTowardBudget = countsTowardBudget
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id).lowercased()
        amountCents = (try? container.decode(Int64.self, forKey: .amountCents)) ?? Int64((try? container.decode(Double.self, forKey: .amountCents)) ?? 0)
        categoryId = try container.decodeIfPresent(String.self, forKey: .categoryId)?.lowercased()
        let occurredRaw = try container.decodeIfPresent(String.self, forKey: .occurredAt) ?? ""
        occurredAt = CloudDate.parse(occurredRaw) ?? Date(timeIntervalSince1970: 0)
        note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
        tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
        countsTowardBudget = try container.decodeIfPresent(Bool.self, forKey: .countsTowardBudget) ?? true
        let createdRaw = try container.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        createdAt = CloudDate.parse(createdRaw) ?? occurredAt
        let updatedRaw = try container.decodeIfPresent(String.self, forKey: .updatedAt) ?? ""
        updatedAt = CloudDate.parse(updatedRaw) ?? createdAt
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(amountCents, forKey: .amountCents)
        if let categoryId {
            try container.encode(categoryId, forKey: .categoryId)
        } else {
            try container.encodeNil(forKey: .categoryId)
        }
        try container.encode(CloudDate.format(occurredAt), forKey: .occurredAt)
        try container.encode(note, forKey: .note)
        try container.encode(tags, forKey: .tags)
        try container.encode(countsTowardBudget, forKey: .countsTowardBudget)
        try container.encode(CloudDate.format(createdAt), forKey: .createdAt)
        try container.encode(CloudDate.format(updatedAt), forKey: .updatedAt)
    }

    func sameContent(as other: CloudExpense) -> Bool {
        amountCents == other.amountCents
            && categoryId == other.categoryId
            && CloudDate.nearlyEqual(occurredAt, other.occurredAt)
            && note == other.note
            && tags == other.tags
            && countsTowardBudget == other.countsTowardBudget
            && CloudDate.nearlyEqual(createdAt, other.createdAt)
    }
}

// MARK: - 月度预算

struct CloudBudget: Codable, Equatable {
    var month: String
    var totalLimitCents: Int64
    /// 分类子预算：key 为小写分类 UUID，value 为分
    var categoryLimits: [String: Int64]
    var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case month
        case totalLimitCents = "total_limit_cents"
        case categoryLimits = "category_limits"
        case updatedAt = "updated_at"
    }

    init(month: String, totalLimitCents: Int64, categoryLimits: [String: Int64], updatedAt: Date) {
        self.month = month
        self.totalLimitCents = totalLimitCents
        self.categoryLimits = categoryLimits
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        month = try container.decode(String.self, forKey: .month)
        let total = (try? container.decode(Int64.self, forKey: .totalLimitCents)) ?? Int64((try? container.decode(Double.self, forKey: .totalLimitCents)) ?? 0)
        totalLimitCents = max(0, total)
        var limits: [String: Int64] = [:]
        if let raw = try? container.decodeIfPresent([String: Double].self, forKey: .categoryLimits) {
            for (key, value) in raw {
                let cents = Int64(value.rounded())
                if cents > 0 { limits[key.lowercased()] = cents }
            }
        }
        categoryLimits = limits
        if let raw = try container.decodeIfPresent(String.self, forKey: .updatedAt), let date = CloudDate.parse(raw) {
            updatedAt = date
        } else {
            updatedAt = Date(timeIntervalSince1970: 0)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(month, forKey: .month)
        try container.encode(totalLimitCents, forKey: .totalLimitCents)
        try container.encode(categoryLimits, forKey: .categoryLimits)
        try container.encode(CloudDate.format(updatedAt), forKey: .updatedAt)
    }

    func sameContent(as other: CloudBudget) -> Bool {
        totalLimitCents == other.totalLimitCents && categoryLimits == other.categoryLimits
    }
}

// MARK: - 账本快照与分类图标映射

/// 一份完整账本（可为本地投影、云端状态或上次同步基线）。
struct CloudSnapshot: Codable, Equatable {
    var categories: [String: CloudCategory] = [:]
    var expenses: [String: CloudExpense] = [:]
    var budgets: [String: CloudBudget] = [:]

    var isEmpty: Bool { categories.isEmpty && expenses.isEmpty && budgets.isEmpty }

    func sameContent(as other: CloudSnapshot) -> Bool {
        if categories.count != other.categories.count || expenses.count != other.expenses.count || budgets.count != other.budgets.count {
            return false
        }
        for (key, value) in categories {
            guard let rhs = other.categories[key], value.sameContent(as: rhs) else { return false }
        }
        for (key, value) in expenses {
            guard let rhs = other.expenses[key], value.sameContent(as: rhs) else { return false }
        }
        for (key, value) in budgets {
            guard let rhs = other.budgets[key], value.sameContent(as: rhs) else { return false }
        }
        return true
    }
}

/// 分类图标映射：本地 SF Symbol ↔ Web 端图标 key（12 个规范图标）。
enum CloudCategoryIcon {
    private static let pairs: [(cloud: String, symbol: String)] = [
        ("food", "fork.knife"),
        ("transport", "car.fill"),
        ("shopping", "bag.fill"),
        ("social", "person.2.fill"),
        ("digital", "laptopcomputer"),
        ("other", "ellipsis.circle.fill"),
        ("coffee", "cup.and.saucer.fill"),
        ("home", "house.fill"),
        ("health", "heart.fill"),
        ("gift", "gift.fill"),
        ("travel", "airplane"),
        ("book", "book.fill")
    ]

    /// Web 端图标 key → 规范 SF Symbol；未知图标回退 other。
    static func sfSymbol(forCloudIcon icon: String) -> String {
        pairs.first(where: { $0.cloud == icon })?.symbol ?? "ellipsis.circle.fill"
    }

    /// 本地 SF Symbol → Web 端图标 key；未收录的 symbol 统一归为 other。
    static func cloudIcon(forSymbol symbol: String) -> String {
        switch symbol {
        case "fork.knife": return "food"
        case "cup.and.saucer.fill": return "coffee"
        case "car.fill", "bus.fill", "tram.fill": return "transport"
        case "airplane": return "travel"
        case "bag.fill", "cart.fill", "gamecontroller.fill", "film.fill", "music.note", "ticket.fill": return "shopping"
        case "person.2.fill": return "social"
        case "laptopcomputer", "iphone", "creditcard.fill": return "digital"
        case "ellipsis.circle.fill", "pawprint.fill", "bolt.fill", "drop.fill", "star.fill", "tag.fill", "paintbrush.fill", "banknote.fill": return "other"
        case "house.fill": return "home"
        case "heart.fill", "cross.case.fill", "dumbbell.fill": return "health"
        case "gift.fill": return "gift"
        case "book.fill": return "book"
        default:
            return pairs.first(where: { $0.symbol == symbol })?.cloud ?? "other"
        }
    }
}

// MARK: - 三方合并（基线 / 本地 / 云端）

struct CloudMergeResult {
    var merged: CloudSnapshot
    var upsertCategories: [CloudCategory] = []
    var upsertExpenses: [CloudExpense] = []
    var upsertBudgets: [CloudBudget] = []
    var deleteCategoryIds: [String] = []
    var deleteExpenseIds: [String] = []
    var deleteBudgetMonths: [String] = []

    var hasPushes: Bool {
        !upsertCategories.isEmpty || !upsertExpenses.isEmpty || !upsertBudgets.isEmpty
            || !deleteCategoryIds.isEmpty || !deleteExpenseIds.isEmpty || !deleteBudgetMonths.isEmpty
    }
}

/// 账本三方合并：
/// - 仅一侧相对基线发生变化 → 采用该侧变更（本地变化写回云端，云端变化应用到本地）；
/// - 两侧同时修改同一实体 → 按 updatedAt 较新者胜出（时间相同或无法判断时云端优先，避免 Web 端数据被旧状态覆盖）；
/// - 一侧删除、另一侧修改 → 修改优先，避免数据丢失；
/// - 同一月份预算在两侧同时新建 → 云端优先（云端会按模板沿用上月总预算与分类子预算）。
enum CloudReconciler {

    private static func unionKeys<T>(_ maps: [Dictionary<String, T>?]) -> Set<String> {
        var keys = Set<String>()
        for map in maps {
            if let map { keys.formUnion(map.keys) }
        }
        return keys
    }

    private static func localWins(localDate: Date, cloudDate: Date) -> Bool {
        localDate.timeIntervalSince(cloudDate) > CloudDate.tolerance
    }

    static func merge(base: CloudSnapshot, local: CloudSnapshot, cloud: CloudSnapshot) -> CloudMergeResult {
        var merged = CloudSnapshot()

        // 1. 预算：两侧同时新建同月预算（基线中不存在）时云端优先
        for key in unionKeys([base.budgets, local.budgets, cloud.budgets]) {
            let b = base.budgets[key]
            let l = local.budgets[key]
            let c = cloud.budgets[key]
            if let l, let c {
                if l.sameContent(as: c) {
                    merged.budgets[key] = c
                } else if let b {
                    if l.sameContent(as: b) {
                        merged.budgets[key] = c
                    } else if c.sameContent(as: b) {
                        merged.budgets[key] = l
                    } else {
                        merged.budgets[key] = localWins(localDate: l.updatedAt, cloudDate: c.updatedAt) ? l : c
                    }
                } else {
                    // 两侧同时新建：云端优先
                    merged.budgets[key] = c
                }
            } else if let b {
                if let l {
                    // 本地仍存在、云端缺失
                    if l.sameContent(as: b) {
                        // 云端删除且本地未修改 → 接受删除
                    } else {
                        // 本地修改优先于云端删除 → 重新上传
                        merged.budgets[key] = l
                    }
                } else if let c {
                    // 本地已删除、云端仍存在
                    if c.sameContent(as: b) {
                        // 云端未修改 → 删除云端
                    } else {
                        // 云端已修改 → 修改优先，恢复本地
                        merged.budgets[key] = c
                    }
                }
            } else {
                // 基线中不存在
                if let l {
                    // 仅本地有 → 上传
                    merged.budgets[key] = l
                } else if let c {
                    // 仅云端有 → 拉取
                    merged.budgets[key] = c
                }
            }
        }

        // 2. 分类（先合并，删除是否被阻断在合并账单后判断）
        for key in unionKeys([base.categories, local.categories, cloud.categories]) {
            let b = base.categories[key]
            let l = local.categories[key]
            let c = cloud.categories[key]
            if let l, let c {
                if l.sameContent(as: c) {
                    merged.categories[key] = c
                } else if let b {
                    if l.sameContent(as: b) {
                        merged.categories[key] = c
                    } else if c.sameContent(as: b) {
                        merged.categories[key] = l
                    } else if localWins(localDate: l.updatedAt, cloudDate: c.updatedAt) {
                        merged.categories[key] = l
                    } else {
                        merged.categories[key] = c
                    }
                } else {
                    // 同 ID 两侧同时新建（如本地重新绑定云端分类 ID 后首次同步）：内容不同则较新者优先
                    merged.categories[key] = localWins(localDate: l.updatedAt, cloudDate: c.updatedAt) ? l : c
                }
            } else if let c {
                if let b {
                    if !c.sameContent(as: b) {
                        // 本地已删除但云端被修改 → 修改优先，恢复本地
                        merged.categories[key] = c
                    }
                    // 本地删除且云端未修改 → 删除云端（若仍有账单引用则在后面恢复）
                } else {
                    // 云端新增分类 → 拉取到本地
                    merged.categories[key] = c
                }
            } else if let l {
                // 云端缺失：本地新增（或云端已删除但本地又修改）→ 保留并上传
                if let b, l.sameContent(as: b) {
                    // 云端删除且本地未修改 → 接受删除
                } else {
                    merged.categories[key] = l
                }
            }
        }

        // 3. 账单
        for key in unionKeys([base.expenses, local.expenses, cloud.expenses]) {
            let b = base.expenses[key]
            let l = local.expenses[key]
            let c = cloud.expenses[key]
            if let l, let c {
                if l.sameContent(as: c) {
                    merged.expenses[key] = c
                } else if let b {
                    if l.sameContent(as: b) {
                        merged.expenses[key] = c
                    } else if c.sameContent(as: b) {
                        merged.expenses[key] = l
                    } else if localWins(localDate: l.updatedAt, cloudDate: c.updatedAt) {
                        merged.expenses[key] = l
                    } else {
                        merged.expenses[key] = c
                    }
                } else {
                    merged.expenses[key] = localWins(localDate: l.updatedAt, cloudDate: c.updatedAt) ? l : c
                }
            } else if let c {
                if let b {
                    if !c.sameContent(as: b) {
                        // 本地已删除但云端已修改 → 修改优先
                        merged.expenses[key] = c
                    }
                    // 本地删除且云端未修改 → 删除云端
                } else {
                    // 云端新增账单 → 拉取到本地
                    merged.expenses[key] = c
                }
            } else if let l {
                if let b, l.sameContent(as: b) {
                    // 云端已删除且本地未修改 → 接受删除
                } else {
                    merged.expenses[key] = l
                }
            }
        }

        // 4. 被账单引用的分类不允许删除（云端外键约束 / 账单不能丢失分类）
        let referencedCategoryIds = Set(merged.expenses.values.compactMap { $0.categoryId })
        for key in referencedCategoryIds {
            if merged.categories[key] == nil, let c = cloud.categories[key] {
                merged.categories[key] = c
            }
        }

        // 5. 计算需要写回云端的操作（与云端当前状态做差量）
        let result = CloudMergeResult(merged: merged)
        var out = result

        for category in merged.categories.values {
            if let remote = cloud.categories[category.id] {
                if !remote.sameContent(as: category) { out.upsertCategories.append(category) }
            } else {
                out.upsertCategories.append(category)
            }
        }
        for id in cloud.categories.keys where merged.categories[id] == nil {
            out.deleteCategoryIds.append(id)
        }

        for expense in merged.expenses.values {
            if let remote = cloud.expenses[expense.id] {
                if !remote.sameContent(as: expense) { out.upsertExpenses.append(expense) }
            } else {
                out.upsertExpenses.append(expense)
            }
        }
        for id in cloud.expenses.keys where merged.expenses[id] == nil {
            out.deleteExpenseIds.append(id)
        }

        for budget in merged.budgets.values {
            if let remote = cloud.budgets[budget.month] {
                if !remote.sameContent(as: budget) { out.upsertBudgets.append(budget) }
            } else {
                out.upsertBudgets.append(budget)
            }
        }
        for month in cloud.budgets.keys where merged.budgets[month] == nil {
            out.deleteBudgetMonths.append(month)
        }

        out.upsertCategories.sort { $0.sortOrder == $1.sortOrder ? $0.id < $1.id : $0.sortOrder < $1.sortOrder }
        out.upsertExpenses.sort { $0.id < $1.id }
        out.upsertBudgets.sort { $0.month < $1.month }
        out.deleteCategoryIds.sort()
        out.deleteExpenseIds.sort()
        out.deleteBudgetMonths.sort()
        return out
    }

    /// 首次同步（云端尚无账单与预算时）：把本地账本与云端已有内容（通常为 Web 自动初始化的默认分类）做并集，
    /// 同 ID 以本地为准（分类重名后云端 ID 已被重绑定到本地，不会出现同 ID 冲突）。
    static func unionForUpload(base: CloudSnapshot, local: CloudSnapshot, cloud: CloudSnapshot) -> CloudMergeResult {
        var merged = cloud
        for (key, category) in local.categories {
            merged.categories[key] = category
        }
        for (key, expense) in local.expenses {
            if let remote = cloud.expenses[key] {
                merged.expenses[key] = localWins(localDate: expense.updatedAt, cloudDate: remote.updatedAt) ? expense : remote
            } else {
                merged.expenses[key] = expense
            }
        }
        for (key, budget) in local.budgets {
            if let remote = cloud.budgets[key] {
                merged.budgets[key] = localWins(localDate: budget.updatedAt, cloudDate: remote.updatedAt) ? budget : remote
            } else {
                merged.budgets[key] = budget
            }
        }
        return diff(merged: merged, cloud: cloud)
    }

    /// 与云端做差量（用于首次上传或测试）。
    static func diff(merged: CloudSnapshot, cloud: CloudSnapshot) -> CloudMergeResult {
        var out = CloudMergeResult(merged: merged)
        for category in merged.categories.values {
            if let remote = cloud.categories[category.id] {
                if !remote.sameContent(as: category) { out.upsertCategories.append(category) }
            } else {
                out.upsertCategories.append(category)
            }
        }
        for id in cloud.categories.keys where merged.categories[id] == nil { out.deleteCategoryIds.append(id) }
        for expense in merged.expenses.values {
            if let remote = cloud.expenses[expense.id] {
                if !remote.sameContent(as: expense) { out.upsertExpenses.append(expense) }
            } else {
                out.upsertExpenses.append(expense)
            }
        }
        for id in cloud.expenses.keys where merged.expenses[id] == nil { out.deleteExpenseIds.append(id) }
        for budget in merged.budgets.values {
            if let remote = cloud.budgets[budget.month] {
                if !remote.sameContent(as: budget) { out.upsertBudgets.append(budget) }
            } else {
                out.upsertBudgets.append(budget)
            }
        }
        for month in cloud.budgets.keys where merged.budgets[month] == nil { out.deleteBudgetMonths.append(month) }
        return out
    }
}

/// 持久化在本地磁盘的同步基线（每个账号一份）。
struct CloudSyncState: Codable {
    var version: Int = 1
    var userId: String
    var lastRev: String
    var base: CloudSnapshot
    var savedAt: Date = Date()
}
