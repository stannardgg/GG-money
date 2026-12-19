import Foundation
import CoreData
import Security
import SQLite3

/// 持久化容器工厂（Core Data / SQLite，Local-First）。
///
/// 设计说明：
/// - 数据模型以代码方式声明，字段与设计文档中的 SwiftData 模型一一对应（Category / Expense / MonthlyBudget）；
/// - 所有金额字段为 Decimal（底层 NSDecimalNumber），杜绝浮点误差；
/// - 遵循 CloudKit 兼容约束：无唯一约束（同月重复预算按 updatedAt 去重合并）、关系全部可选、不使用 Transformable；
/// - 开启 iCloud 同步且应用具备 CloudKit 权限时使用 `NSPersistentCloudKitContainer` 私有数据库同步，
///   未签名 / 缺少权限时自动回退本地 SQLite 存储。
enum ModelContainerFactory {
    static let cloudContainerID = "iCloud.com.budgetpulse.app"

    /// 检查当前进程签名是否具备 CloudKit 容器权限（ad-hoc 签名无此权限，直接初始化 NSPersistentCloudKitContainer 会触发 SIGTRAP 崩溃）。
    static var hasCloudKitEntitlement: Bool {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        let key = "com.apple.developer.icloud-container-identifiers" as CFString
        guard let value = SecTaskCopyValueForEntitlement(task, key, nil) else { return false }
        if let list = value as? [String] {
            return list.contains(cloudContainerID)
        }
        return false
    }

    // MARK: - 容器创建

    static func makeContainer() -> NSPersistentContainer {
        let cloudEnabled = UserDefaults.standard.bool(forKey: AppStorageKeys.cloudSyncEnabled)

        if cloudEnabled && hasCloudKitEntitlement {
            let cloud = NSPersistentCloudKitContainer(name: "BudgetPulse", managedObjectModel: sharedModel)
            configure(container: cloud, cloud: true)
            var loadError: Error?
            cloud.loadPersistentStores { _, error in
                loadError = error
            }
            if loadError == nil {
                return cloud
            }
            NSLog("[BudgetPulse] CloudKit 容器初始化失败（需签名与 iCloud 能力），回退本地存储：\(loadError?.localizedDescription ?? "")")
        } else if cloudEnabled {
            NSLog("[BudgetPulse] 当前构建缺少 iCloud/CloudKit 签名权限，已自动回退本地 SQLite 存储。")
        }

        let local = NSPersistentContainer(name: "BudgetPulse", managedObjectModel: sharedModel)
        configure(container: local, cloud: false)
        var localError: Error?
        local.loadPersistentStores { _, error in
            localError = error
        }
        if let localError {
            NSLog("[BudgetPulse] 本地存储加载失败，临时使用内存存储：\(localError.localizedDescription)")
            let memory = NSPersistentContainer(name: "BudgetPulseMemory", managedObjectModel: sharedModel)
            let description = NSPersistentStoreDescription()
            description.type = NSInMemoryStoreType
            description.url = URL(fileURLWithPath: "/dev/null")
            description.shouldAddStoreAsynchronously = false
            memory.persistentStoreDescriptions = [description]
            memory.loadPersistentStores { _, error in
                if let error {
                    NSLog("[BudgetPulse] 内存存储初始化失败：\(error.localizedDescription)")
                }
            }
            configureContext(memory.viewContext)
            return memory
        }
        return local
    }

    /// 自检用：纯内存存储（不落盘、不影响用户数据）
    static func makeInMemoryContainer() -> NSPersistentContainer {
        let container = NSPersistentContainer(name: "BudgetPulseSelfTest", managedObjectModel: sharedModel)
        let description = NSPersistentStoreDescription()
        description.type = NSInMemoryStoreType
        description.url = URL(fileURLWithPath: "/dev/null")
        description.shouldAddStoreAsynchronously = false
        container.persistentStoreDescriptions = [description]
        container.loadPersistentStores { _, error in
            if let error { NSLog("[BudgetPulse] 自检内存存储初始化失败：\(error.localizedDescription)") }
        }
        configureContext(container.viewContext)
        return container
    }

    private static func configure(container: NSPersistentContainer, cloud: Bool) {
        guard let description = container.persistentStoreDescriptions.first else {
            configureContext(container.viewContext)
            return
        }
        description.shouldAddStoreAsynchronously = false
        description.shouldMigrateStoreAutomatically = true
        description.shouldInferMappingModelAutomatically = true
        // 诊断 / 自动化测试可通过环境变量指定存储文件（如针对数据库副本验证迁移），避免触碰真实账本
        if let override = ProcessInfo.processInfo.environment["BP_STORE_URL"], !override.isEmpty {
            description.url = URL(fileURLWithPath: override)
        }
        // 旧版遗留的空持久化历史表会导致新增字段的轻量迁移失败，迁移前先清理
        prepareLegacyStoreForMigration(at: description.url)
        if cloud {
            description.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: cloudContainerID)
        }
        container.persistentStoreDescriptions = [description]
        configureContext(container.viewContext)
    }

    // MARK: - 旧库迁移预处理

    /// 旧版本曾以 NSPersistentCloudKitContainer 打开过本地库，遗留了空的持久化历史表（ACHANGE / ATRANSACTION / ATRANSACTIONSTRING）。
    /// 模型新增可选字段触发 Core Data 轻量迁移时，持久化历史迁移会在空表上触发 `SELECT MAX(Z_PK) FROM (null)` 而失败；
    /// 这里在打开存储前检查：若模型哈希不同（需要迁移）且三张历史表均为空，则先删除空的遗留历史表，再交给 Core Data 完成标准轻量迁移。
    /// 账本数据（分类 / 账单 / 预算）不受影响；历史表非空或不存在时不作任何处理。
    private static func prepareLegacyStoreForMigration(at url: URL?) {
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return }
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let db = handle else {
            if handle != nil { sqlite3_close(handle) }
            return
        }
        defer { sqlite3_close(db) }

        guard let storedHashes = readStoredModelVersionHashes(db: db) else { return }
        var needsMigration = false
        for (entity, hash) in sharedModel.entityVersionHashesByName {
            if let stored = storedHashes[entity] {
                if stored != hash { needsMigration = true; break }
            } else {
                needsMigration = true
                break
            }
        }
        guard needsMigration else { return }

        let historyTables = ["ACHANGE", "ATRANSACTION", "ATRANSACTIONSTRING"]
        for table in historyTables {
            guard let count = rowCount(db: db, table: table), count == 0 else { return }
        }
        guard sqlite3_exec(db, "BEGIN IMMEDIATE;", nil, nil, nil) == SQLITE_OK else { return }
        var ok = true
        for table in historyTables where sqlite3_exec(db, "DROP TABLE IF EXISTS \(table);", nil, nil, nil) != SQLITE_OK {
            ok = false
            break
        }
        sqlite3_exec(db, ok ? "COMMIT;" : "ROLLBACK;", nil, nil, nil)
        if ok {
            NSLog("[BudgetPulse] 已清理空的遗留持久化历史表，交由 Core Data 完成轻量迁移")
        }
    }

    private static func readStoredModelVersionHashes(db: OpaquePointer) -> [String: Data]? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT Z_PLIST FROM Z_METADATA LIMIT 1;", -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW, let bytes = sqlite3_column_blob(statement, 0) else { return nil }
        let length = Int(sqlite3_column_bytes(statement, 0))
        let data = Data(bytes: bytes, count: length)
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let hashes = plist["NSStoreModelVersionHashes"] as? [String: Data] else { return nil }
        return hashes
    }

    private static func rowCount(db: OpaquePointer, table: String) -> Int? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM \(table);", -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return Int(sqlite3_column_int64(statement, 0))
    }

    private static func configureContext(_ context: NSManagedObjectContext) {
        context.automaticallyMergesChangesFromParent = true
        context.mergePolicy = NSMergePolicy.mergeByPropertyObjectTrump
        context.undoManager = nil
    }

    // MARK: - 代码声明 NSManagedObjectModel

    static let sharedModel: NSManagedObjectModel = buildModel()

    private static func buildModel() -> NSManagedObjectModel {
        let model = NSManagedObjectModel()

        let category = makeEntity(name: "Category", class: Category.self)
        let expense = makeEntity(name: "Expense", class: Expense.self)
        let budget = makeEntity(name: "MonthlyBudget", class: MonthlyBudget.self)

        // Category 属性
        category.properties = [
            makeAttribute("uuid", type: .UUIDAttributeType),
            makeAttribute("name", type: .stringAttributeType),
            makeAttribute("symbolName", type: .stringAttributeType),
            makeAttribute("colorHex", type: .stringAttributeType),
            makeAttribute("sortOrder", type: .integer64AttributeType),
            makeAttribute("isArchived", type: .booleanAttributeType),
            makeAttribute("updatedAt", type: .dateAttributeType)
        ]

        // Expense 属性
        expense.properties = [
            makeAttribute("uuid", type: .UUIDAttributeType),
            makeAttribute("amountNumber", type: .decimalAttributeType),
            makeAttribute("occurredAt", type: .dateAttributeType),
            makeAttribute("note", type: .stringAttributeType),
            makeAttribute("tagsRaw", type: .stringAttributeType),
            makeAttribute("countsTowardBudget", type: .booleanAttributeType),
            makeAttribute("createdAt", type: .dateAttributeType),
            makeAttribute("updatedAt", type: .dateAttributeType)
        ]

        // MonthlyBudget 属性
        budget.properties = [
            makeAttribute("uuid", type: .UUIDAttributeType),
            makeAttribute("monthKey", type: .stringAttributeType),
            makeAttribute("totalLimitNumber", type: .decimalAttributeType),
            makeAttribute("updatedAt", type: .dateAttributeType),
            makeAttribute("categoryLimitsRaw", type: .stringAttributeType)
        ]

        // 关系：Category <-> Expense（删除分类仅置空账单的分类引用，不删除历史账单）
        let categoryExpenses = makeRelationship("expensesSet", destination: expense, toMany: true, deleteRule: .nullifyDeleteRule)
        let expenseCategory = makeRelationship("category", destination: category, toMany: false, deleteRule: .nullifyDeleteRule)
        categoryExpenses.inverseRelationship = expenseCategory
        expenseCategory.inverseRelationship = categoryExpenses

        category.properties += [categoryExpenses]
        expense.properties += [expenseCategory]

        model.entities = [category, expense, budget]
        return model
    }

    private static func makeEntity(name: String, class managedClass: AnyClass) -> NSEntityDescription {
        let entity = NSEntityDescription()
        entity.name = name
        entity.managedObjectClassName = NSStringFromClass(managedClass)
        return entity
    }

    private static func makeAttribute(_ name: String, type: NSAttributeType) -> NSAttributeDescription {
        let attribute = NSAttributeDescription()
        attribute.name = name
        attribute.attributeType = type
        attribute.isOptional = true
        return attribute
    }

    private static func makeRelationship(
        _ name: String,
        destination: NSEntityDescription,
        toMany: Bool,
        deleteRule: NSDeleteRule
    ) -> NSRelationshipDescription {
        let relationship = NSRelationshipDescription()
        relationship.name = name
        relationship.destinationEntity = destination
        relationship.minCount = 0
        relationship.maxCount = toMany ? 0 : 1
        relationship.deleteRule = deleteRule
        relationship.isOptional = true
        return relationship
    }
}

/// 应用偏好键值
enum AppStorageKeys {
    static let didBootstrap = "bp.didBootstrap"
    static let sampleDataActive = "bp.sampleDataActive"
    static let cloudSyncEnabled = "bp.cloudSyncEnabled"
    static let menuBarDisplayMode = "bp.menuBarDisplayMode"
    static let monthStartDay = "bp.monthStartDay"
    // LLM 配置
    static let llmPreset = "bp.llm.preset"
    static let llmBaseURL = "bp.llm.baseURL"
    static let llmModel = "bp.llm.model"
    static let llmOfflineFallback = "bp.llm.offlineFallback"
    // MCP
    static let mcpEnabled = "bp.mcp.enabled"
    static let mcpPort = "bp.mcp.port"
}
