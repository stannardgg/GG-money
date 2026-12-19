import Foundation
import CoreData

enum RepositoryError: LocalizedError {
    case categoryHasExpenses(Int)
    case invalidAmount

    var errorDescription: String? {
        switch self {
        case .categoryHasExpenses(let count):
            return "该分类下还有 \(count) 笔历史账单，无法删除。可改为「归档」，归档后不影响历史统计。"
        case .invalidAmount:
            return "金额必须大于 0"
        }
    }
}

/// 账本数据仓库：统一封装 Core Data 读写、去重合并、月度预算自动创建与示例数据。
@MainActor
final class LedgerRepository {
    let container: NSPersistentContainer
    var context: NSManagedObjectContext { container.viewContext }

    static let defaultTotalLimit: Decimal = 4000

    /// 本地账本发生写入时回调（用于触发云同步尽早推送；应用云端数据时不触发）
    var onChange: (@MainActor () -> Void)?
    /// 正在应用云端快照时置为 true，避免把远端变更误判为本地修改
    var isApplyingExternal = false

    init(container: NSPersistentContainer) {
        self.container = container
    }

    // MARK: - 默认数据与启动

    func bootstrap(now: Date = Date()) {
        seedDefaultCategoriesIfNeeded()

        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: AppStorageKeys.didBootstrap) {
            defaults.set(true, forKey: AppStorageKeys.didBootstrap)
            seedSampleData(now: now)
            defaults.set(true, forKey: AppStorageKeys.sampleDataActive)
        } else {
            _ = ensureMonthlyBudget(for: DateHelpers.monthKey(for: now), now: now)
        }
        normalizeBudgets()
        save()
    }

    private func seedDefaultCategoriesIfNeeded() {
        let request = NSFetchRequest<Category>(entityName: "Category")
        let count = (try? context.count(for: request)) ?? 0
        guard count == 0 else { return }
        let defaults: [(String, String, String)] = [
            ("餐饮零食", "fork.knife", "#FF9500"),
            ("交通出行", "car.fill", "#0A84FF"),
            ("购物娱乐", "bag.fill", "#FF375F"),
            ("社交聚餐", "person.2.fill", "#BF5AF2"),
            ("数码订阅", "laptopcomputer", "#5E5CE6"),
            ("其他额外", "ellipsis.circle.fill", "#8E8E93")
        ]
        for (index, item) in defaults.enumerated() {
            Category.create(in: context, name: item.0, symbolName: item.1, colorHex: item.2, sortOrder: index)
        }
        save()
    }

    func save() {
        guard context.hasChanges else { return }
        do {
            try context.save()
            if !isApplyingExternal { onChange?() }
        } catch {
            NSLog("[BudgetPulse] 保存失败：\(error.localizedDescription)")
        }
    }

    // MARK: - 查询

    func allExpenses() -> [Expense] {
        let request = NSFetchRequest<Expense>(entityName: "Expense")
        request.sortDescriptors = [NSSortDescriptor(key: "occurredAt", ascending: false)]
        return (try? context.fetch(request)) ?? []
    }

    func expenses(inMonth monthKey: String) -> [Expense] {
        let interval = DateHelpers.monthInterval(forMonthKey: monthKey)
        let request = NSFetchRequest<Expense>(entityName: "Expense")
        request.predicate = NSPredicate(format: "occurredAt >= %@ AND occurredAt < %@", interval.start as NSDate, interval.end as NSDate)
        request.sortDescriptors = [NSSortDescriptor(key: "occurredAt", ascending: false)]
        return (try? context.fetch(request)) ?? []
    }

    func allCategories() -> [Category] {
        let request = NSFetchRequest<Category>(entityName: "Category")
        request.sortDescriptors = [NSSortDescriptor(key: "sortOrder", ascending: true)]
        return (try? context.fetch(request)) ?? []
    }

    func activeCategories() -> [Category] {
        allCategories().filter { !$0.isArchived }
    }

    func allBudgets() -> [MonthlyBudget] {
        let request = NSFetchRequest<MonthlyBudget>(entityName: "MonthlyBudget")
        request.sortDescriptors = [NSSortDescriptor(key: "monthKey", ascending: true)]
        return (try? context.fetch(request)) ?? []
    }

    private func budgets(forMonthKey key: String) -> [MonthlyBudget] {
        let request = NSFetchRequest<MonthlyBudget>(entityName: "MonthlyBudget")
        request.predicate = NSPredicate(format: "monthKey == %@", key)
        return (try? context.fetch(request)) ?? []
    }

    /// 去重后的各月预算列表（同 monthKey 取 updatedAt 最新）
    func canonicalBudgets() -> [MonthlyBudget] {
        normalizeBudgets()
        return allBudgets()
    }

    // MARK: - 预算（含跨月模板沿用与去重合并）

    /// 同一 monthKey 若有多条（CloudKit 双端离线同时创建），保留 updatedAt 最新一条并删除其余。
    @discardableResult
    func normalizeBudgets() -> Int {
        let budgets = allBudgets()
        let grouped = Dictionary(grouping: budgets, by: { $0.monthKey })
        var removed = 0
        for (_, group) in grouped where group.count > 1 {
            let sorted = group.sorted { $0.updatedAt > $1.updatedAt }
            for extra in sorted.dropFirst() {
                context.delete(extra)
                removed += 1
            }
        }
        if removed > 0 {
            context.processPendingChanges()
            save()
        }
        return removed
    }

    /// 获取指定月份预算；不存在时自动创建：沿用上月月度预算，无上月则使用默认额度。
    @discardableResult
    func ensureMonthlyBudget(for monthKey: String, now: Date = Date()) -> MonthlyBudget {
        let existing = budgets(forMonthKey: monthKey)
        if !existing.isEmpty {
            let sorted = existing.sorted { $0.updatedAt > $1.updatedAt }
            for extra in sorted.dropFirst() { context.delete(extra) }
            if existing.count > 1 {
                context.processPendingChanges()
                save()
            }
            return sorted[0]
        }

        // 查找上月作为模板
        let previousKey = DateHelpers.shiftMonthKey(monthKey, by: -1)
        let previousBudgets = budgets(forMonthKey: previousKey).sorted { $0.updatedAt > $1.updatedAt }

        let budget: MonthlyBudget
        if let previous = previousBudgets.first {
            budget = MonthlyBudget.create(in: context, monthKey: monthKey, totalLimit: previous.totalLimit, updatedAt: now)
            // 与 Web 端一致：新月沿用上月总预算的同时沿用分类子预算
            budget.categoryLimitsRaw = previous.categoryLimitsRaw
        } else {
            budget = MonthlyBudget.create(in: context, monthKey: monthKey, totalLimit: Self.defaultTotalLimit, updatedAt: now)
        }
        save()
        return budget
    }

    func setTotalLimit(_ amount: Decimal, monthKey: String, now: Date = Date()) {
        let budget = ensureMonthlyBudget(for: monthKey, now: now)
        budget.totalLimit = max(0, amount).rounded(2)
        budget.updatedAt = now
        save()
    }

    /// 将指定月份的月度预算复制到另一个月份
    func copyBudgetTemplate(from sourceKey: String, to targetKey: String, now: Date = Date()) {
        let source = ensureMonthlyBudget(for: sourceKey, now: now)
        let target = ensureMonthlyBudget(for: targetKey, now: now)
        target.totalLimit = source.totalLimit
        target.updatedAt = now
        save()
    }

    // MARK: - 账单写入

    @discardableResult
    func addExpense(
        amount: Decimal,
        category: Category?,
        occurredAt: Date = Date(),
        note: String = "",
        tags: [String] = [],
        countsTowardBudget: Bool = true
    ) -> Expense? {
        let value = amount.rounded(2)
        guard value > 0 else { return nil }
        let monthKey = DateHelpers.monthKey(for: occurredAt)
        ensureMonthlyBudget(for: monthKey)
        let expense = Expense.create(
            in: context,
            amount: value,
            category: category,
            occurredAt: occurredAt,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            tags: tags,
            countsTowardBudget: countsTowardBudget
        )
        save()
        return expense
    }

    func updateExpense(
        _ expense: Expense,
        amount: Decimal,
        category: Category?,
        occurredAt: Date,
        note: String,
        tags: [String],
        countsTowardBudget: Bool
    ) {
        let value = amount.rounded(2)
        guard value > 0 else { return }
        expense.amount = value
        expense.category = category
        expense.occurredAt = occurredAt
        expense.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        expense.tags = tags
        expense.countsTowardBudget = countsTowardBudget
        expense.updatedAt = Date()
        ensureMonthlyBudget(for: DateHelpers.monthKey(for: occurredAt))
        save()
    }

    func deleteExpense(_ expense: Expense) {
        context.delete(expense)
        save()
    }

    func deleteAllExpenses() {
        for expense in allExpenses() {
            context.delete(expense)
        }
        save()
    }

    // MARK: - 分类管理

    @discardableResult
    func addCategory(name: String, symbolName: String, colorHex: String) -> Category? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let maxOrder = (allCategories().map(\.sortOrder).max() ?? -1) + 1
        let category = Category.create(in: context, name: trimmed, symbolName: symbolName, colorHex: colorHex, sortOrder: maxOrder)
        save()
        return category
    }

    func updateCategory(_ category: Category, name: String, symbolName: String, colorHex: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        category.name = trimmed
        category.symbolName = symbolName
        category.colorHex = colorHex
        category.updatedAt = Date()
        save()
    }

    func setCategoryArchived(_ category: Category, archived: Bool) {
        category.isArchived = archived
        category.updatedAt = Date()
        save()
    }

    /// 删除分类：仅当没有任何历史账单时允许（否则引导用户使用归档）
    func deleteCategory(_ category: Category) throws {
        let expenseCount = category.expenses.count
        if expenseCount > 0 {
            throw RepositoryError.categoryHasExpenses(expenseCount)
        }
        context.delete(category)
        save()
    }

    /// 在当前排序中上移 / 下移一个分类
    func moveCategory(_ category: Category, direction: Int) {
        var ordered = allCategories()
        guard let index = ordered.firstIndex(where: { $0.id == category.id }) else { return }
        let target = index + direction
        guard ordered.indices.contains(target) else { return }
        ordered.swapAt(index, target)
        let stamp = Date()
        for (i, item) in ordered.enumerated() where item.sortOrder != i {
            item.sortOrder = i
            item.updatedAt = stamp
        }
        save()
    }

    // MARK: - 示例数据

    /// 首次启动或用户手动载入：写入最近 6 个月预算模板与示例账单
    @discardableResult
    func seedSampleData(now: Date = Date()) -> Int {
        let categories = activeCategories().isEmpty ? allCategories() : activeCategories()
        guard !categories.isEmpty else { return 0 }

        let currentKey = DateHelpers.monthKey(for: now, startDay: 1)
        let cal = DateHelpers.calendar
        let templates = SampleData.budgetTemplates(now: now, months: 6)
        var inserted = 0

        for template in templates {
            let budget = ensureMonthlyBudget(for: template.monthKey, now: now)
            // 已有当月预算（如启动时自动创建）则沿用其额度，避免覆盖用户设置
            if budget.totalLimit <= 0 {
                budget.totalLimit = template.totalLimit
            }
            budget.updatedAt = calendarSafeDate(template.monthKey, now: now)

            let interval = DateHelpers.monthInterval(forMonthKey: template.monthKey, startDay: 1)
            let daysInMonth = DateHelpers.daysInMonth(for: interval.start)
            let isCurrent = template.monthKey == currentKey
            let maxDay = isCurrent ? cal.component(.day, from: now) : daysInMonth
            let entries = SampleData.entries(monthKey: template.monthKey, maxDay: maxDay, now: now)
            for entry in entries {
                guard let category = categories.first(where: { $0.name == entry.categoryName }) else { continue }
                var occurred = entry.occurredAt
                if isCurrent && occurred > now {
                    occurred = now.addingTimeInterval(-Double(30 + inserted * 7) * 60)
                }
                Expense.create(
                    in: context,
                    amount: entry.amount,
                    category: category,
                    occurredAt: occurred,
                    note: entry.note,
                    tags: entry.tags,
                    countsTowardBudget: entry.countsTowardBudget
                )
                inserted += 1
            }
            context.processPendingChanges()
        }
        UserDefaults.standard.set(true, forKey: AppStorageKeys.sampleDataActive)
        save()
        return inserted
    }

    private func calendarSafeDate(_ monthKey: String, now: Date) -> Date {
        let interval = DateHelpers.monthInterval(forMonthKey: monthKey)
        if DateHelpers.monthKey(for: now) == monthKey { return now }
        return interval.start
    }

    /// 清空全部账单，恢复为干净的初始状态（保留分类与当前月默认预算模板）
    func clearAllData(now: Date = Date()) {
        deleteAllExpenses()
        let currentKey = DateHelpers.monthKey(for: now)

        // 清理当前月之外的所有预算记录
        for budget in allBudgets() where budget.monthKey != currentKey {
            context.delete(budget)
        }
        context.processPendingChanges()
        save()

        let budget = ensureMonthlyBudget(for: currentKey, now: now)
        budget.totalLimit = Self.defaultTotalLimit
        budget.updatedAt = now
        budget.categoryLimitsRaw = nil
        UserDefaults.standard.set(false, forKey: AppStorageKeys.sampleDataActive)
        save()
    }

    // MARK: - 备份恢复

    /// 导入 JSON 备份，返回导入的账单条数
    @discardableResult
    func importBackup(_ payload: ExportService.BackupPayload) -> Int {
        var categoryByName: [String: Category] = [:]
        for category in allCategories() { categoryByName[category.name] = category }

        func resolveCategory(_ name: String) -> Category? {
            if name.isEmpty { return nil }
            if let existing = categoryByName[name] { return existing }
            let order = (allCategories().map(\.sortOrder).max() ?? -1) + 1
            let created = Category.create(in: context, name: name, symbolName: "tag.fill", colorHex: "#8E8E93", sortOrder: order)
            categoryByName[name] = created
            return created
        }

        for item in payload.budgets {
            let budget = ensureMonthlyBudget(for: item.monthKey)
            budget.totalLimit = item.totalLimit.rounded(2)
            budget.updatedAt = Date()
        }
        save()

        var count = 0
        for item in payload.expenses {
            let category = resolveCategory(item.categoryName)
            _ = addExpense(
                amount: item.amount,
                category: category,
                occurredAt: item.occurredAt,
                note: item.note,
                tags: item.tags,
                countsTowardBudget: item.countsTowardBudget
            )
            count += 1
        }
        UserDefaults.standard.set(false, forKey: AppStorageKeys.sampleDataActive)
        save()
        return count
    }
}
