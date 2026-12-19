import SwiftUI
import Observation
import CoreData

/// 全局应用模型：持有数据容器、仓库、AI 编排器与分钟级时钟（用于跨日 / 跨月自动刷新）。
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    let container: NSPersistentContainer
    let repo: LedgerRepository
    let agent: AgentOrchestrator
    /// 账号云同步（与 Web 端 / iPhone 端共用同一账号账本）
    let cloudSync: CloudSyncService

    /// 当前时间（每 30 秒刷新一次，驱动「今日 / 本月剩余天数 / 跨月重置」自动更新）
    var now: Date = Date()

    /// 侧边栏当前页面
    var selectedSection: SidebarSection = .dashboard

    /// 账本数据版本号：每次写入后递增，驱动各视图从仓库重新读取
    var dataRevision: Int = 0

    /// 每月预算起始日（1...31，默认 1 号），修改后实时驱动所有视图重新计算本月周期与预算数据
    var monthStartDay: Int = DateHelpers.monthStartDay {
        didSet {
            let clamped = DateHelpers.clampStartDay(monthStartDay)
            if clamped != monthStartDay {
                monthStartDay = clamped
                return
            }
            defaults.set(clamped, forKey: AppStorageKeys.monthStartDay)
            let key = DateHelpers.monthKey(for: now, startDay: clamped)
            lastMonthKey = key
            repo.ensureMonthlyBudget(for: key, now: now)
            dataRevision += 1
        }
    }

    private var timer: Timer?
    private var lastMonthKey: String
    private let defaults = UserDefaults.standard

    private init() {
        container = ModelContainerFactory.makeContainer()
        repo = LedgerRepository(container: container)
        agent = AgentOrchestrator(repo: repo)
        cloudSync = CloudSyncService(repo: repo)
        lastMonthKey = DateHelpers.monthKey(for: Date())
        repo.bootstrap()
        // 云端合并结果写入本地后刷新界面数据版本
        cloudSync.onRemoteApplied = { [weak self] in
            self?.bump()
        }
        cloudSync.start()
        MCPServer.shared.configure(tools: agent.tools)
        if defaults.bool(forKey: AppStorageKeys.mcpEnabled) {
            let savedPort = UInt16(defaults.integer(forKey: AppStorageKeys.mcpPort))
            MCPServer.shared.start(port: savedPort == 0 ? 8765 : savedPort)
        }
        startClock()
    }

    private func startClock() {
        let newTimer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
        // 跨日通知（系统唤醒 / 午夜）立即刷新
        NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func tick() {
        now = Date()
        let key = DateHelpers.monthKey(for: now, startDay: monthStartDay)
        if key != lastMonthKey {
            lastMonthKey = key
            // 跨周期（每月起始日 00:00）：自动创建新周期预算并沿用上月模板
            repo.ensureMonthlyBudget(for: key, now: now)
            dataRevision += 1
        }
    }

    func bump() {
        dataRevision += 1
    }

    /// 当前周期 key（随 monthStartDay 动态变化）
    var currentMonthKey: String { DateHelpers.monthKey(for: now, startDay: monthStartDay) }

    // MARK: - 视图读取快照（每次 dataRevision 变化后重新计算）

    /// 全部账单（occurredAt 倒序）
    var allExpensesSorted: [Expense] {
        _ = dataRevision
        return repo.allExpenses()
    }

    /// 全部分类（按 sortOrder）
    var allCategoriesSorted: [Category] {
        _ = dataRevision
        return repo.allCategories()
    }

    /// 启用中的分类（按 sortOrder）
    var activeCategoriesSorted: [Category] {
        _ = dataRevision
        return repo.activeCategories()
    }

    /// 规范化后的全部月度预算记录
    var allBudgets: [MonthlyBudget] {
        _ = dataRevision
        return repo.canonicalBudgets()
    }
}
