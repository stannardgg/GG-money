import Foundation
import CoreData

/// 应用支持目录辅助（与 KeychainHelper 使用同一私有目录）。
enum AppSupportPaths {
    static var directory: URL {
        let fm = FileManager.default
        // 诊断 / 自动化测试可通过环境变量重定向应用支持目录，避免读写用户真实数据与备份
        if let override = ProcessInfo.processInfo.environment["BP_APPSUPPORT_DIR"], !override.isEmpty {
            let dir = URL(fileURLWithPath: override, isDirectory: true)
            if !fm.fileExists(atPath: dir.path) {
                try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            return dir
        }
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let dir = base.appendingPathComponent("BudgetPulse", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    static var cloudSyncStateURL: URL {
        directory.appendingPathComponent("cloud-sync-state.json")
    }
}

/// 本地 Core Data 账本 ↔ 云同步快照：投影、应用远端合并结果、分类 ID 重绑定与同步前备份。
@MainActor
extension LedgerRepository {

    // MARK: - 金额换算（Decimal 元 ↔ 整数分）

    static func cents(from amount: Decimal) -> Int64 {
        let value = (amount * Decimal(100)).rounded(0)
        return NSDecimalNumber(decimal: value).int64Value
    }

    static func amount(fromCents cents: Int64) -> Decimal {
        Decimal(cents) / Decimal(100)
    }

    // MARK: - 本地账本 → 云快照（规范化投影）

    func projectCloudSnapshot() -> CloudSnapshot {
        var snapshot = CloudSnapshot()
        let epoch = Date(timeIntervalSince1970: 0)

        for category in allCategories() {
            let id = category.uuid.uuidString.lowercased()
            guard snapshot.categories[id] == nil else { continue }
            snapshot.categories[id] = CloudCategory(
                id: id,
                name: category.name,
                icon: CloudCategoryIcon.cloudIcon(forSymbol: category.symbolName),
                colorHex: category.colorHex.uppercased(),
                sortOrder: Int(category.sortOrder),
                isArchived: category.isArchived,
                updatedAt: category.updatedAt ?? epoch
            )
        }

        for expense in allExpenses() {
            let id = expense.uuid.uuidString.lowercased()
            guard snapshot.expenses[id] == nil else { continue }
            snapshot.expenses[id] = CloudExpense(
                id: id,
                amountCents: Self.cents(from: expense.amount),
                categoryId: expense.category?.uuid.uuidString.lowercased(),
                occurredAt: expense.occurredAt,
                note: expense.note,
                tags: expense.tags,
                countsTowardBudget: expense.countsTowardBudget,
                createdAt: expense.createdAt,
                updatedAt: expense.updatedAt ?? epoch
            )
        }

        // 同月重复预算（旧版本 / 多端离线可能产生）：取 updatedAt 最新的一条
        let canonical = allBudgets().sorted { $0.updatedAt > $1.updatedAt }
        for budget in canonical {
            let month = budget.monthKey
            guard CloudAPI.isMonthKey(month), snapshot.budgets[month] == nil else { continue }
            snapshot.budgets[month] = CloudBudget(
                month: month,
                totalLimitCents: Self.cents(from: budget.totalLimit),
                categoryLimits: budget.categoryLimits.filter { $0.value > 0 },
                updatedAt: budget.updatedAt
            )
        }
        return snapshot
    }

    // MARK: - 将合并后的目标账本写回本地（差量更新）

    /// 把目标快照应用为本地账本：新增缺失记录、更新变化记录、删除目标中已不存在的记录。
    /// 返回本地是否发生实际变更。
    @discardableResult
    func applyCloudSnapshot(_ target: CloudSnapshot) -> Bool {
        let wasApplying = isApplyingExternal
        isApplyingExternal = true
        defer { isApplyingExternal = wasApplying }
        var changed = false

        // 1. 分类
        var categoriesById: [String: Category] = [:]
        for category in allCategories() {
            let id = category.uuid.uuidString.lowercased()
            if categoriesById[id] == nil { categoriesById[id] = category }
        }
        for (id, remote) in target.categories {
            if let local = categoriesById[id] {
                let symbol = Self.resolvedSymbol(localSymbol: local.symbolName, cloudIcon: remote.icon)
                let remoteHex = remote.colorHex.uppercased()
                let remoteUpdated = remote.updatedAt
                let needsUpdate = local.name != remote.name
                    || local.symbolName != symbol
                    || local.colorHex.uppercased() != remoteHex
                    || Int(local.sortOrder) != remote.sortOrder
                    || local.isArchived != remote.isArchived
                    || local.updatedAt == nil
                    || !CloudDate.nearlyEqual(local.updatedAt ?? .distantPast, remoteUpdated)
                if needsUpdate {
                    local.name = remote.name
                    local.symbolName = symbol
                    local.colorHex = remoteHex
                    local.sortOrder = remote.sortOrder
                    local.isArchived = remote.isArchived
                    local.updatedAt = remoteUpdated
                    changed = true
                }
            } else if let uuid = UUID(uuidString: id) {
                let created = Category.create(
                    in: context,
                    name: remote.name,
                    symbolName: CloudCategoryIcon.sfSymbol(forCloudIcon: remote.icon),
                    colorHex: remote.colorHex.uppercased(),
                    sortOrder: remote.sortOrder
                )
                created.uuid = uuid
                created.isArchived = remote.isArchived
                created.updatedAt = remote.updatedAt
                categoriesById[id] = created
                changed = true
            }
        }

        // 2. 账单
        var expensesById: [String: Expense] = [:]
        for expense in allExpenses() {
            let id = expense.uuid.uuidString.lowercased()
            if expensesById[id] == nil { expensesById[id] = expense }
        }
        for (id, remote) in target.expenses {
            let category = remote.categoryId.flatMap { categoriesById[$0] }
            let amount = Self.amount(fromCents: remote.amountCents)
            if let local = expensesById[id] {
                var dirty = false
                if Self.cents(from: local.amount) != remote.amountCents { local.amount = amount; dirty = true }
                if local.category?.uuid != category?.uuid { local.category = category; dirty = true }
                if !CloudDate.nearlyEqual(local.occurredAt, remote.occurredAt) { local.occurredAt = remote.occurredAt; dirty = true }
                if local.note != remote.note { local.note = remote.note; dirty = true }
                if local.tags != remote.tags { local.tags = remote.tags; dirty = true }
                if local.countsTowardBudget != remote.countsTowardBudget { local.countsTowardBudget = remote.countsTowardBudget; dirty = true }
                if !CloudDate.nearlyEqual(local.createdAt, remote.createdAt) { local.createdAt = remote.createdAt; dirty = true }
                if local.updatedAt == nil || !CloudDate.nearlyEqual(local.updatedAt!, remote.updatedAt) {
                    local.updatedAt = remote.updatedAt
                    dirty = true
                }
                if dirty { changed = true }
            } else if let uuid = UUID(uuidString: id) {
                let created = Expense.create(
                    in: context,
                    amount: amount,
                    category: category,
                    occurredAt: remote.occurredAt,
                    note: remote.note,
                    tags: remote.tags,
                    countsTowardBudget: remote.countsTowardBudget
                )
                created.uuid = uuid
                created.createdAt = remote.createdAt
                created.updatedAt = remote.updatedAt
                expensesById[id] = created
                changed = true
            }
        }

        // 3. 预算
        var budgetsByMonth = Dictionary(grouping: allBudgets(), by: { $0.monthKey })
        for (month, remote) in target.budgets {
            let total = Self.amount(fromCents: remote.totalLimitCents)
            if let locals = budgetsByMonth[month], !locals.isEmpty {
                let sorted = locals.sorted { $0.updatedAt > $1.updatedAt }
                for extra in sorted.dropFirst() {
                    context.delete(extra)
                    changed = true
                }
                let local = sorted[0]
                var dirty = false
                if Self.cents(from: local.totalLimit) != remote.totalLimitCents { local.totalLimit = total; dirty = true }
                if local.categoryLimits != remote.categoryLimits { local.categoryLimits = remote.categoryLimits; dirty = true }
                if !CloudDate.nearlyEqual(local.updatedAt, remote.updatedAt) { local.updatedAt = remote.updatedAt; dirty = true }
                if dirty { changed = true }
                budgetsByMonth[month] = [local]
            } else {
                let created = MonthlyBudget.create(in: context, monthKey: month, totalLimit: total, updatedAt: remote.updatedAt)
                created.categoryLimits = remote.categoryLimits
                budgetsByMonth[month] = [created]
                changed = true
            }
        }

        // 4. 删除目标中不存在的本地记录（先删账单，再删预算，最后删分类）
        for (id, local) in expensesById where target.expenses[id] == nil {
            context.delete(local)
            changed = true
        }
        for (month, locals) in budgetsByMonth where target.budgets[month] == nil {
            for budget in locals {
                context.delete(budget)
                changed = true
            }
        }
        for (id, local) in categoriesById where target.categories[id] == nil {
            context.delete(local)
            changed = true
        }

        if changed {
            context.processPendingChanges()
            do {
                try context.save()
            } catch {
                NSLog("[BudgetPulse] 应用云端账本保存失败：\(error.localizedDescription)")
            }
        }
        return changed
    }

    /// 同族图标（如本地 `bus.fill` 与云端 `transport`）保留本地 SF Symbol 样式，避免同步后图标跳变。
    private static func resolvedSymbol(localSymbol: String, cloudIcon: String) -> String {
        if CloudCategoryIcon.cloudIcon(forSymbol: localSymbol) == cloudIcon {
            return localSymbol
        }
        return CloudCategoryIcon.sfSymbol(forCloudIcon: cloudIcon)
    }

    // MARK: - 分类 ID 重绑定（云端重名分类冲突时采用云端 ID）

    /// 把本地分类的 uuid 改为云端同名分类的 uuid（保持 Core Data 关系引用不变）。
    @discardableResult
    func rebindCategoryUUID(from oldId: String, to newId: String) -> Bool {
        guard let oldUUID = UUID(uuidString: oldId), let newUUID = UUID(uuidString: newId) else { return false }
        let all = allCategories()
        guard let category = all.first(where: { $0.uuid == oldUUID }) else { return false }
        if all.contains(where: { $0.uuid == newUUID }) { return false }
        category.uuid = newUUID
        category.updatedAt = Date()
        save()
        return true
    }

    // MARK: - 同步前本地备份

    /// 首次同步将以云端覆盖本地前，把当前本地账本导出为 JSON 备份（保存在应用支持目录）。
    @discardableResult
    func backupLocalLedger(reason: String) -> URL? {
        let expenses = allExpenses()
        let budgets = allBudgets()
        guard !expenses.isEmpty || !budgets.isEmpty else { return nil }
        do {
            let data = try ExportService.jsonData(expenses: expenses, budgets: budgets)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let name = "同步前本地备份-\(formatter.string(from: Date())).json"
            let url = AppSupportPaths.directory.appendingPathComponent(name)
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            NSLog("[BudgetPulse] 同步前备份失败：\(error.localizedDescription)")
            return nil
        }
    }
}
