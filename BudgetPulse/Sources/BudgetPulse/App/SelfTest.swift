import Foundation
import CoreData

/// 内置自检（`BudgetPulse --selftest`）：在独立的纯内存数据库中验证仓库、预算计算、解析、导出与离线 Agent 流程，
/// 不读写用户的真实账本数据。
@MainActor
enum SelfTest {
    private static var passed = 0
    private static var failed = 0
    private static var failures: [String] = []

    static func run() async -> Int32 {
        setvbuf(stdout, nil, _IONBF, 0)
        passed = 0; failed = 0; failures = []
        let savedStartDay = UserDefaults.standard.object(forKey: AppStorageKeys.monthStartDay)
        UserDefaults.standard.set(1, forKey: AppStorageKeys.monthStartDay)
        defer { restore(UserDefaults.standard, key: AppStorageKeys.monthStartDay, value: savedStartDay) }

        let container = ModelContainerFactory.makeInMemoryContainer()
        let repo = LedgerRepository(container: container)
        repo.bootstrap()
        let now = Date()

        // 1. 默认分类与预算
        let categories = repo.activeCategories()
        check(categories.count == 6, "预置 6 个分类，实际 \(categories.count)")
        check(categories.map(\.name) == ["餐饮零食", "交通出行", "购物娱乐", "社交聚餐", "数码订阅", "其他额外"], "分类名称与顺序应为预置序列")
        let key = DateHelpers.monthKey(for: now)
        let budget = BudgetService.canonicalBudget(for: key, in: repo.canonicalBudgets())
        check(budget?.totalLimit == 4000, "默认总预算 4000，实际 \(budget?.totalLimit.description ?? "nil")")

        // 2. 记账 / 更新 / 不计入预算
        guard let food = categories.first(where: { $0.name == "餐饮零食" }),
              let transport = categories.first(where: { $0.name == "交通出行" }) else {
            print("❌ 找不到预置分类"); return 1
        }
        let e1 = repo.addExpense(amount: 32, category: food, occurredAt: now, note: "咖啡", tags: ["可报销"])
        let e2 = repo.addExpense(amount: 45.5, category: transport, occurredAt: now, note: "加班打车")
        let e3 = repo.addExpense(amount: 100, category: food, occurredAt: now, note: "不计入", countsTowardBudget: false)
        check(e1 != nil && e2 != nil && e3 != nil, "新增 3 笔账单")
        check(repo.allExpenses().count == 3, "账单总数 3，实际 \(repo.allExpenses().count)")
        check(e1?.tags == ["可报销"], "标签持久化")
        var summary = BudgetService.summary(monthKey: key, budgets: repo.canonicalBudgets(), expenses: repo.allExpenses(), categories: repo.activeCategories(), now: now)
        check(summary.spent == 77.5, "已支出应为 77.5（不含不计入预算的 100），实际 \(summary.spent)")
        check(summary.remaining == 3922.5, "剩余预算 3922.5，实际 \(summary.remaining)")
        let expectedDaysLeft = DateHelpers.daysLeftInMonth(from: now)
        check(summary.daysLeft == expectedDaysLeft, "剩余天数 \(expectedDaysLeft)，实际 \(summary.daysLeft)")

        // 更新账单金额
        if let e1 {
            repo.updateExpense(e1, amount: 40, category: food, occurredAt: now, note: "咖啡升级", tags: ["可报销", "加班"], countsTowardBudget: true)
        }
        summary = BudgetService.summary(monthKey: key, budgets: repo.canonicalBudgets(), expenses: repo.allExpenses(), categories: repo.activeCategories(), now: now)
        check(summary.spent == 85.5, "更新后已支出 85.5，实际 \(summary.spent)")
        check(e1?.tags == ["可报销", "加班"], "标签更新")

        // 3. 月度总预算更新与分类支出汇总
        repo.setTotalLimit(4200, monthKey: key, now: now)
        let breakdown = BudgetService.categorySpending(monthKey: key, categories: repo.activeCategories(), expenses: repo.allExpenses())
        let transportRow = breakdown.items.first(where: { $0.name == "交通出行" })
        check(transportRow?.amount == 45.5, "交通出行支出 45.5，实际 \(transportRow?.amount.description ?? "nil")")
        check(breakdown.total == 85.5, "分类支出合计 85.5，实际 \(breakdown.total)")
        let foodRow = breakdown.items.first(where: { $0.name == "餐饮零食" })
        check(foodRow?.amount == 40, "餐饮零食支出 40，实际 \(foodRow?.amount.description ?? "nil")")

        // 4. 跨月沿用模板
        let nextKey = DateHelpers.shiftMonthKey(key, by: 1)
        let nextBudget = repo.ensureMonthlyBudget(for: nextKey, now: now)
        check(nextBudget.totalLimit == 4200, "次月沿用总预算 4200，实际 \(nextBudget.totalLimit)")
        // 再调用一次不重复创建
        _ = repo.ensureMonthlyBudget(for: nextKey, now: now)
        check(repo.canonicalBudgets().filter { $0.monthKey == nextKey }.count == 1, "同月预算去重")

        // 5. 快捷自然语言解析
        let active = repo.activeCategories()
        if let p = QuickInputParser.parse("咖啡 32", categories: active, now: now) {
            check(p.amount == 32 && p.categoryName == "餐饮零食", "解析「咖啡 32」→ 餐饮零食 ¥32，实际 \(p.categoryName ?? "nil") ¥\(p.amount)")
        } else { fail("解析「咖啡 32」失败") }
        if let p = QuickInputParser.parse("打车 45.5 加班", categories: active, now: now) {
            check(p.amount == 45.5 && p.categoryName == "交通出行" && p.note.contains("加班"), "解析「打车 45.5 加班」→ 交通出行 ¥45.5 备注含加班，实际 \(p.categoryName ?? "nil") \(p.note)")
        } else { fail("解析「打车 45.5 加班」失败") }
        if let p = QuickInputParser.parse("昨天 聚餐 268 #AA", categories: active, now: now) {
            let yesterday = DateHelpers.calendar.date(byAdding: .day, value: -1, to: now) ?? now
            check(p.amount == 268 && p.categoryName == "社交聚餐" && p.tags == ["AA"] && DateHelpers.calendar.isDate(p.occurredAt, inSameDayAs: yesterday), "解析「昨天 聚餐 268 #AA」→ 社交聚餐 ¥268 标签 [AA] 昨天，实际 \(p.categoryName ?? "nil") \(p.tags) \(DateHelpers.dayString(p.occurredAt))")
        } else { fail("解析「昨天 聚餐 268 #AA」失败") }
        check(QuickInputParser.parse("没有金额", categories: active, now: now) == nil, "无金额输入应解析失败")

        // 6. 统计
        let expenses = repo.allExpenses()
        let budgets = repo.canonicalBudgets()
        let buckets = AnalyticsService.buckets(for: .month, expenses: expenses, now: now)
        check(buckets.count == DateHelpers.calendar.component(.day, from: now), "本月按日分桶数量 = 今日日期（截至今日）")
        check((buckets.reduce(0) { $0 + $1.amount }) == 85.5, "日桶合计 85.5")
        let trend = AnalyticsService.monthlyTrend(months: 6, budgets: budgets, expenses: expenses, now: now)
        check(trend.count == 6 && trend.last?.monthKey == key, "近 6 月趋势点数与当前月")
        check(trend.last?.spent == 85.5 && trend.last?.limit == 4200, "当前月趋势点 spent=85.5 limit=4200，实际 \(trend.last?.spent ?? -1)/\(trend.last?.limit ?? -1)")
        let top = AnalyticsService.topExpenses(in: .month, expenses: expenses, now: now, limit: 5)
        check(top.first?.amount == 45.5, "大额 Top1 为 45.5，实际 \(top.first?.amount.description ?? "nil")")
        let prevKey = DateHelpers.shiftMonthKey(key, by: -1)
        let comparison = AnalyticsService.compare(monthA: prevKey, monthB: key, categories: active, expenses: expenses)
        check(comparison.totalA == 0 && comparison.totalB == 85.5, "环比：上月 0，本月 85.5")

        // 7. 导出 / 备份往返
        let csv = ExportService.csvString(expenses: expenses)
        check(csv.contains("日期,时间,分类,金额") && csv.contains("45.5"), "CSV 含表头与金额 45.5")
        do {
            let data = try ExportService.jsonData(expenses: expenses, budgets: budgets)
            let payload = try ExportService.parseBackup(data)
            check(payload.expenses.count == 3 && payload.budgets.count == 2, "JSON 备份往返（3 笔账单 / 2 个月预算），实际 \(payload.expenses.count)/\(payload.budgets.count)")
            // 导入到另一个空仓库验证
            let targetRepo = LedgerRepository(container: ModelContainerFactory.makeInMemoryContainer())
            targetRepo.bootstrap()
            let imported = targetRepo.importBackup(payload)
            check(imported == 3, "导入备份 3 笔，实际 \(imported)")
        } catch {
            fail("导出/备份往返失败：\(error.localizedDescription)")
        }

        // 8. 分类管理保护与删除
        do {
            try repo.deleteCategory(food)
            fail("仍有账单的分类不应允许删除")
        } catch {
            check(true, "有账单的分类删除被拦截")
        }
        if let e3 { repo.deleteExpense(e3) }
        let cat = repo.addCategory(name: "宠物开销", symbolName: "pawprint.fill", colorHex: "#30D158")
        check(cat != nil, "新增分类")
        if let cat {
            repo.updateCategory(cat, name: "宠物", symbolName: "pawprint.fill", colorHex: "#30D158")
            check(cat.name == "宠物", "编辑分类名称")
            repo.setCategoryArchived(cat, archived: true)
            let catID = cat.id
            check(!repo.activeCategories().contains(where: { $0.id == catID }), "归档后不在启用列表")
            try? repo.deleteCategory(cat)
            check(!repo.allCategories().contains(where: { $0.id == catID }), "归档分类可删除")
        }

        // 9. 本地工具调用（与云端 Tool Calling 相同的工具层）
        let registry = LedgerToolRegistry(repo: repo)
        check(registry.definitions().count == 5, "5 个工具定义，实际 \(registry.definitions().count)")
        let toolBudget = registry.execute(name: "get_budget_status", argumentsJSON: "{\"month\":\"\(key)\"}")
        check(!toolBudget.isError && toolBudget.card != nil, "get_budget_status 返回预算卡片")
        let toolQuery = registry.execute(name: "query_expenses", argumentsJSON: "{\"keyword\":\"咖啡\",\"limit\":5}")
        check(!toolQuery.isError && toolQuery.json.contains("咖啡"), "query_expenses 关键词筛选")
        let toolBreak = registry.execute(name: "get_category_breakdown", argumentsJSON: "{\"month\":\"\(key)\"}")
        check(!toolBreak.isError && toolBreak.card != nil, "get_category_breakdown 返回卡片")
        let toolCompare = registry.execute(name: "compare_monthly_spending", argumentsJSON: "{\"month_a\":\"\(prevKey)\",\"month_b\":\"\(key)\"}")
        check(!toolCompare.isError && toolCompare.card != nil, "compare_monthly_spending 返回卡片")
        let before = repo.allExpenses().count
        let toolProposal = registry.execute(name: "propose_record_expense", argumentsJSON: "{\"amount\":18,\"category_name\":\"餐饮零食\",\"note\":\"奶茶\",\"occurred_at\":\"\(DateHelpers.dayString(now))\"}")
        check(!toolProposal.isError && repo.allExpenses().count == before, "propose_record_expense 只生成草稿不直接入库")
        let toolBad = registry.execute(name: "propose_record_expense", argumentsJSON: "{\"amount\":-3,\"category_name\":\"餐饮零食\"}")
        check(toolBad.isError, "非法金额被工具拒绝")

        // 10. 离线 Agent 流程（强制离线规则引擎，不触网）
        let defaults = UserDefaults.standard
        let savedBase = defaults.object(forKey: AppStorageKeys.llmBaseURL)
        let savedModel = defaults.object(forKey: AppStorageKeys.llmModel)
        let savedPreset = defaults.object(forKey: AppStorageKeys.llmPreset)
        let savedOffline = defaults.object(forKey: AppStorageKeys.llmOfflineFallback)
        defaults.set("", forKey: AppStorageKeys.llmBaseURL)
        defaults.set("", forKey: AppStorageKeys.llmModel)
        defaults.set(LLMPreset.custom.rawValue, forKey: AppStorageKeys.llmPreset)
        defaults.set(true, forKey: AppStorageKeys.llmOfflineFallback)

        let agent = AgentOrchestrator(repo: repo)
        agent.send("本月还剩多少预算")
        await waitUntil { !agent.isStreaming && agent.messages.count >= 2 }
        let reply = agent.messages.last
        check(reply?.cards.contains(where: { if case .budgetStatus = $0.kind { return true } else { return false } }) == true, "离线问答：预算卡片")
        check(reply?.text.contains("还剩") == true, "离线问答：回答文案")

        agent.clearConversation()
        let beforeSend = repo.allExpenses().count
        agent.send("记一笔：咖啡 12")
        await waitUntil { !agent.isStreaming && agent.messages.count >= 2 }
        let proposalMessage = agent.messages.last
        var proposalID: UUID?
        if let card = proposalMessage?.cards.first(where: { if case .proposal = $0.kind { return true } else { return false } }) {
            proposalID = card.id
        }
        check(proposalID != nil, "离线记账：生成待确认草稿卡片")
        check(repo.allExpenses().count == beforeSend, "草稿未确认前不写入账本")
        if let proposalID {
            agent.confirmProposal(cardID: proposalID)
            check(repo.allExpenses().count == beforeSend + 1, "点击确认后写入账本")
        }

        // 恢复偏好
        restore(defaults, key: AppStorageKeys.llmBaseURL, value: savedBase)
        restore(defaults, key: AppStorageKeys.llmModel, value: savedModel)
        restore(defaults, key: AppStorageKeys.llmPreset, value: savedPreset)
        restore(defaults, key: AppStorageKeys.llmOfflineFallback, value: savedOffline)

        // 11. 自定义每月起始日（动态周期切分与跨月边界）
        let d2026_12_16 = DateHelpers.date(fromDayString: "2026-12-16")!
        let d2026_12_10 = DateHelpers.date(fromDayString: "2026-12-10")!
        let d2026_11_25 = DateHelpers.date(fromDayString: "2026-11-25")!
        let d2026_02_28 = DateHelpers.date(fromDayString: "2026-02-28")!
        let d2026_02_27 = DateHelpers.date(fromDayString: "2026-02-27")!
        check(DateHelpers.monthKey(for: d2026_12_16, startDay: 1) == "2026-12", "起始日 1 号：12/16 归属 2026-12")
        check(DateHelpers.monthKey(for: d2026_12_16, startDay: 15) == "2026-12", "起始日 15 号：12/16 归属 2026-12")
        check(DateHelpers.monthKey(for: d2026_12_16, startDay: 20) == "2026-11", "起始日 20 号：12/16 归属 2026-11")
        check(DateHelpers.monthKey(for: d2026_02_28, startDay: 31) == "2026-02", "起始日 31 号：平年 2/28 自动截断归属 2026-02")
        check(DateHelpers.monthKey(for: d2026_02_27, startDay: 31) == "2026-01", "起始日 31 号：平年 2/27 归属 2026-01")
        check(DateHelpers.cycleRangeText(forMonthKey: "2026-12", startDay: 15) == "12月15日 – 1月14日", "起始日 15 号周期文案")
        // 在独立内存库中验证不同起始日下的动态统计
        let cycleRepo = LedgerRepository(container: ModelContainerFactory.makeInMemoryContainer())
        cycleRepo.bootstrap(now: d2026_12_16)
        if let catFood = cycleRepo.activeCategories().first {
            cycleRepo.addExpense(amount: 100, category: catFood, occurredAt: d2026_11_25, note: "11月25日")
            cycleRepo.addExpense(amount: 200, category: catFood, occurredAt: d2026_12_10, note: "12月10日")
            cycleRepo.addExpense(amount: 300, category: catFood, occurredAt: d2026_12_16, note: "12月16日")
            // 起始日 1 号：12月包含 12/10(200) + 12/16(300) = 500
            UserDefaults.standard.set(1, forKey: AppStorageKeys.monthStartDay)
            let s1 = BudgetService.summary(monthKey: DateHelpers.monthKey(for: d2026_12_16), budgets: cycleRepo.canonicalBudgets(), expenses: cycleRepo.allExpenses(), categories: cycleRepo.activeCategories(), now: d2026_12_16)
            check(s1.spent == 500, "起始日 1 号本月支出应为 500，实际 \(s1.spent)")
            // 起始日 15 号：12/15~1/14 仅包含 12/16(300)
            UserDefaults.standard.set(15, forKey: AppStorageKeys.monthStartDay)
            let s15 = BudgetService.summary(monthKey: DateHelpers.monthKey(for: d2026_12_16), budgets: cycleRepo.canonicalBudgets(), expenses: cycleRepo.allExpenses(), categories: cycleRepo.activeCategories(), now: d2026_12_16)
            check(s15.spent == 300 && s15.daysLeft == 30, "起始日 15 号本周期支出 300、剩 30 天，实际 \(s15.spent)/\(s15.daysLeft)")
            // 起始日 20 号：11/20~12/19 包含 11/25(100) + 12/10(200) + 12/16(300) = 600
            UserDefaults.standard.set(20, forKey: AppStorageKeys.monthStartDay)
            let s20 = BudgetService.summary(monthKey: DateHelpers.monthKey(for: d2026_12_16), budgets: cycleRepo.canonicalBudgets(), expenses: cycleRepo.allExpenses(), categories: cycleRepo.activeCategories(), now: d2026_12_16)
            check(s20.spent == 600 && s20.daysLeft == 4, "起始日 20 号本周期支出 600、剩 4 天，实际 \(s20.spent)/\(s20.daysLeft)")
        }

        // 12. 云同步：时间解析、图标映射、三方合并与本地快照往返（纯离线，不触网）
        await runCloudSyncTests()

        print("\n===== BudgetPulse 自检结果 =====")
        print("通过 \(passed) 项，失败 \(failed) 项")
        for item in failures { print("  ❌ \(item)") }
        return failed == 0 ? 0 : 1
    }

    // MARK: - 12. 云同步逻辑

    private static func runCloudSyncTests() async {
        // 12.1 时间解析（覆盖云端真实返回的 +08:00 / 6 位微秒 / Z 格式）
        let samples = [
            "2026-12-16T19:06:56.719693+08:00",
            "2026-12-16T10:15:30.123+08:00",
            "2026-12-16T10:15:30+08:00",
            "2026-12-16T11:06:47.618813Z",
            "2026-12-16T10:15:30.123Z"
        ]
        check(samples.allSatisfy { CloudDate.parse($0) != nil }, "云端时间戳格式（微秒 / 时区偏移 / Z）均可解析")
        let parsedA = CloudDate.parse("2026-12-16T10:15:30.123+08:00")
        let parsedB = CloudDate.parse("2026-12-16T02:15:30.123Z")
        check(parsedA != nil && parsedB != nil && CloudDate.nearlyEqual(parsedA!, parsedB!), "带时区偏移与 UTC 的同一时刻解析一致")
        let fixed = Date(timeIntervalSince1970: 1797416130.123)
        let formatted = CloudDate.format(fixed)
        check(CloudDate.parse(formatted).map { CloudDate.nearlyEqual($0, fixed) } == true, "上传时间格式往返一致：\(formatted)")

        // 12.2 分类图标映射
        let iconPairs: [(String, String)] = [("food", "fork.knife"), ("transport", "car.fill"), ("shopping", "bag.fill"), ("social", "person.2.fill"), ("digital", "laptopcomputer"), ("other", "ellipsis.circle.fill"), ("coffee", "cup.and.saucer.fill"), ("home", "house.fill"), ("health", "heart.fill"), ("gift", "gift.fill"), ("travel", "airplane"), ("book", "book.fill")]
        check(iconPairs.allSatisfy { CloudCategoryIcon.sfSymbol(forCloudIcon: $0.0) == $0.1 && CloudCategoryIcon.cloudIcon(forSymbol: $0.1) == $0.0 }, "12 个规范分类图标双向映射一致")
        check(CloudCategoryIcon.cloudIcon(forSymbol: "bus.fill") == "transport", "本地同族图标（bus.fill）归入 transport")
        check(CloudCategoryIcon.cloudIcon(forSymbol: "pawprint.fill") == "other", "未收录图标归入 other")

        // 12.3 三方合并
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let catFood = CloudCategory(id: "c1", name: "餐饮零食", icon: "food", colorHex: "#FF9500", sortOrder: 0, isArchived: false, updatedAt: t0)
        let catPet = CloudCategory(id: "c2", name: "宠物", icon: "health", colorHex: "#30D158", sortOrder: 1, isArchived: false, updatedAt: t0)
        func exp(_ id: String, cents: Int64, cat: String?, updated: Date, note: String = "n", occurred: Date = t0) -> CloudExpense {
            CloudExpense(id: id, amountCents: cents, categoryId: cat, occurredAt: occurred, note: note, tags: [], countsTowardBudget: true, createdAt: t0, updatedAt: updated)
        }
        func budget(_ month: String, cents: Int64, limits: [String: Int64] = [:], updated: Date) -> CloudBudget {
            CloudBudget(month: month, totalLimitCents: cents, categoryLimits: limits, updatedAt: updated)
        }

        var base = CloudSnapshot()
        base.categories = ["c1": catFood, "c2": catPet]
        let e1 = exp("e1", cents: 1000, cat: "c1", updated: t0)
        let e2 = exp("e2", cents: 2000, cat: "c2", updated: t0)
        base.expenses = ["e1": e1, "e2": e2]
        let b12 = budget("2026-12", cents: 400000, limits: ["c1": 100000], updated: t0)
        base.budgets = ["2026-12": b12]

        // (a) 仅云端变化 → 采用云端，无推送
        var cloudA = base
        cloudA.expenses["e1"] = exp("e1", cents: 1500, cat: "c1", updated: t0.addingTimeInterval(10))
        let resultA = CloudReconciler.merge(base: base, local: base, cloud: cloudA)
        check(resultA.merged.expenses["e1"]?.amountCents == 1500, "仅云端修改账单 → 合并结果采用云端")
        check(!resultA.hasPushes, "仅云端变化 → 不产生云端推送")

        // (b) 仅本地变化 → 推送本地
        var localB = base
        localB.expenses["e3"] = exp("e3", cents: 3300, cat: "c1", updated: t0.addingTimeInterval(10), note: "本地新增")
        let resultB = CloudReconciler.merge(base: base, local: localB, cloud: base)
        check(resultB.merged.expenses["e3"]?.note == "本地新增", "仅本地新增账单 → 合并结果保留本地")
        check(resultB.upsertExpenses.map(\.id) == ["e3"], "仅本地新增账单 → 生成一条推送")

        // (b2) 仅云端新增账单 / 分类 → 拉取（不得误删云端新增数据）
        var cloudB2 = base
        cloudB2.expenses["e9"] = exp("e9", cents: 5200, cat: "c1", updated: t0.addingTimeInterval(10), note: "手机新增")
        let catNew = CloudCategory(id: "c9", name: "旅行基金", icon: "travel", colorHex: "#64D2FF", sortOrder: 9, isArchived: false, updatedAt: t0.addingTimeInterval(10))
        cloudB2.categories["c9"] = catNew
        let resultB2 = CloudReconciler.merge(base: base, local: base, cloud: cloudB2)
        check(resultB2.merged.expenses["e9"]?.note == "手机新增" && resultB2.merged.categories["c9"]?.name == "旅行基金", "仅云端新增账单与分类 → 合并结果保留云端新增")
        check(resultB2.deleteExpenseIds.isEmpty && resultB2.deleteCategoryIds.isEmpty && !resultB2.hasPushes, "仅云端新增 → 不产生任何删除或推送")

        // (c) 两侧同时修改同一账单：较新者胜出
        var localC = base
        localC.expenses["e1"] = exp("e1", cents: 1100, cat: "c1", updated: t0.addingTimeInterval(20), note: "本地新")
        var cloudC = base
        cloudC.expenses["e1"] = exp("e1", cents: 1300, cat: "c1", updated: t0.addingTimeInterval(10), note: "云端旧")
        let resultC1 = CloudReconciler.merge(base: base, local: localC, cloud: cloudC)
        check(resultC1.merged.expenses["e1"]?.note == "本地新" && resultC1.upsertExpenses.map(\.id) == ["e1"], "并发修改：本地较新时本地胜出并推送")
        var localC2 = base
        localC2.expenses["e1"] = exp("e1", cents: 1100, cat: "c1", updated: t0.addingTimeInterval(5), note: "本地旧")
        let resultC2 = CloudReconciler.merge(base: base, local: localC2, cloud: cloudC)
        check(resultC2.merged.expenses["e1"]?.note == "云端旧" && !resultC2.hasPushes, "并发修改：云端较新时云端胜出且不推送")

        // (d) 本地删除 + 云端未变 → 删除云端
        var localD = base
        localD.expenses.removeValue(forKey: "e2")
        let resultD = CloudReconciler.merge(base: base, local: localD, cloud: base)
        check(resultD.merged.expenses["e2"] == nil && resultD.deleteExpenseIds == ["e2"], "本地删除且云端未变 → 删除云端账单")

        // (e) 本地删除 + 云端修改 → 修改优先（恢复本地）
        var localE = base
        localE.expenses.removeValue(forKey: "e1")
        let resultE = CloudReconciler.merge(base: base, local: localE, cloud: cloudA)
        check(resultE.merged.expenses["e1"]?.amountCents == 1500 && resultE.deleteExpenseIds.isEmpty, "本地删除但云端已修改 → 保留云端修改并恢复本地")

        // (f) 云端删除 + 本地修改 → 本地修改优先并重新上传
        var cloudF = base
        cloudF.expenses.removeValue(forKey: "e1")
        let resultF = CloudReconciler.merge(base: base, local: localC, cloud: cloudF)
        check(resultF.merged.expenses["e1"]?.note == "本地新" && resultF.upsertExpenses.map(\.id) == ["e1"], "云端删除但本地已修改 → 保留本地并重新上传")

        // (g) 同月预算两侧同时新建（基线无）→ 云端优先
        var localG = base
        localG.budgets["2027-01"] = budget("2027-01", cents: 300000, limits: [:], updated: t0.addingTimeInterval(30))
        var cloudG = base
        cloudG.budgets["2027-01"] = budget("2027-01", cents: 480000, limits: ["c1": 150000], updated: t0.addingTimeInterval(5))
        let resultG = CloudReconciler.merge(base: base, local: localG, cloud: cloudG)
        check(resultG.merged.budgets["2027-01"]?.totalLimitCents == 480000 && resultG.merged.budgets["2027-01"]?.categoryLimits["c1"] == 150000, "同月预算两侧同时新建 → 云端优先（保留分类子预算）")
        check(!resultG.hasPushes, "同月预算云端优先 → 不覆盖云端")

        // (h) 被账单引用的分类不允许删除
        var localH = base
        localH.categories.removeValue(forKey: "c2")
        let resultH = CloudReconciler.merge(base: base, local: localH, cloud: base)
        check(resultH.merged.categories["c2"] != nil && !resultH.deleteCategoryIds.contains("c2"), "分类被云端账单引用时阻止删除并恢复")

        // (i) 本地修改预算总额时保留分类子预算
        var localI = base
        localI.budgets["2026-12"] = budget("2026-12", cents: 500000, limits: ["c1": 100000], updated: t0.addingTimeInterval(30))
        let resultI = CloudReconciler.merge(base: base, local: localI, cloud: base)
        check(resultI.upsertBudgets.first?.totalLimitCents == 500000 && resultI.upsertBudgets.first?.categoryLimits["c1"] == 100000, "本地修改总预算 → 上传时保留分类子预算")

        // 12.4 本地 Core Data ↔ 云快照往返
        let repo = LedgerRepository(container: ModelContainerFactory.makeInMemoryContainer())
        repo.bootstrap(now: t0)
        guard let localFood = repo.activeCategories().first(where: { $0.name == "餐饮零食" }) else {
            fail("云同步往返：找不到默认分类")
            return
        }
        // 本地使用同族图标 bus.fill（项目内交通出行默认是 car.fill，这里改成 bus.fill 验证图标不跳变）
        localFood.symbolName = "bus.fill"
        repo.save()
        repo.addExpense(amount: 32.5, category: localFood, occurredAt: t0, note: "咖啡", tags: ["日常"], countsTowardBudget: true)
        repo.setTotalLimit(4200, monthKey: DateHelpers.monthKey(for: t0), now: t0)
        let projected = repo.projectCloudSnapshot()
        check(projected.expenses.values.contains(where: { $0.amountCents == 3250 && $0.note == "咖啡" && $0.tags == ["日常"] }), "本地账本投影：金额 32.5 元 → 3250 分、备注与标签完整")
        check(projected.categories.values.contains(where: { $0.name == "餐饮零食" && $0.icon == "transport" }), "本地账本投影：bus.fill 归类为 transport 图标")

        // 应用一份远端快照（含新分类、新账单、预算分类子预算），再投影应完全一致
        var remote = CloudSnapshot()
        let rFood = CloudCategory(id: "aaaaaaaa-0000-4000-8000-000000000001", name: "餐饮零食", icon: "coffee", colorHex: "#FF9500", sortOrder: 0, isArchived: false, updatedAt: t0.addingTimeInterval(100))
        let rPet = CloudCategory(id: "aaaaaaaa-0000-4000-8000-000000000002", name: "宠物", icon: "health", colorHex: "#30D158", sortOrder: 1, isArchived: false, updatedAt: t0.addingTimeInterval(100))
        remote.categories = [rFood.id: rFood, rPet.id: rPet]
        let rExp1 = CloudExpense(id: "bbbbbbbb-0000-4000-8000-000000000001", amountCents: 12800, categoryId: rPet.id, occurredAt: t0, note: "猫粮", tags: ["宠物"], countsTowardBudget: false, createdAt: t0, updatedAt: t0.addingTimeInterval(100))
        let rExp2 = CloudExpense(id: "bbbbbbbb-0000-4000-8000-000000000002", amountCents: 3900, categoryId: rFood.id, occurredAt: t0.addingTimeInterval(3600), note: "Web 咖啡", tags: [], countsTowardBudget: true, createdAt: t0, updatedAt: t0.addingTimeInterval(100))
        remote.expenses = [rExp1.id: rExp1, rExp2.id: rExp2]
        let monthKey = DateHelpers.monthKey(for: t0)
        let rBudget = CloudBudget(month: monthKey, totalLimitCents: 480000, categoryLimits: [rPet.id: 50000, rFood.id: 150000], updatedAt: t0.addingTimeInterval(100))
        remote.budgets = [monthKey: rBudget]

        let applied = repo.applyCloudSnapshot(remote)
        check(applied, "应用远端快照：本地发生变更")
        let after = repo.projectCloudSnapshot()
        check(after.sameContent(as: remote), "应用远端快照后本地投影与云端快照内容一致（分类 / 账单 / 预算及分类子预算）")
        check(after.expenses.values.contains(where: { $0.note == "Web 咖啡" && $0.amountCents == 3900 }), "远端账单「Web 咖啡」已写入本地")
        check(repo.allExpenses().contains(where: { $0.category?.name == "宠物" && $0.amount == Decimal(string: "128.00") }), "远端账单分类关系与金额（128 元 = 12800 分）正确")
        check(after.categories.values.contains(where: { $0.name == "餐饮零食" && $0.icon == "coffee" }) && repo.activeCategories().contains(where: { $0.name == "餐饮零食" && $0.symbolName == "cup.and.saucer.fill" }), "远端修改图标 food→coffee 后本地同步为 cup.and.saucer.fill")

        // 再次应用同一远端快照应无变更（幂等）
        check(!repo.applyCloudSnapshot(remote), "重复应用同一远端快照为幂等（不产生多余写入）")

        // 本地修改总预算后再次投影：分类子预算仍保留
        repo.setTotalLimit(5000, monthKey: monthKey, now: t0.addingTimeInterval(200))
        let afterBudget = repo.projectCloudSnapshot()
        check(afterBudget.budgets[monthKey]?.totalLimitCents == 500000 && afterBudget.budgets[monthKey]?.categoryLimits[rPet.id] == 50000, "本地修改总预算后保留云端分类子预算")

        // 本地删除账单 → 投影已不含该账单
        if let target = repo.allExpenses().first(where: { $0.note == "Web 咖啡" }) {
            repo.deleteExpense(target)
        }
        let afterDelete = repo.projectCloudSnapshot()
        check(afterDelete.expenses.count == 1 && !afterDelete.expenses.values.contains(where: { $0.note == "Web 咖啡" }), "本地删除账单后投影同步移除")

        // 基线持久化往返
        let state = CloudSyncState(userId: "u1", lastRev: "rev:7", base: remote)
        if let data = try? JSONEncoder().encode(state), let decoded = try? JSONDecoder().decode(CloudSyncState.self, from: data) {
            check(decoded.userId == "u1" && decoded.lastRev == "rev:7" && decoded.base.sameContent(as: remote), "同步基线 JSON 编解码往返一致")
        } else {
            fail("同步基线 JSON 编解码失败")
        }
    }

    private static func waitUntil(_ condition: @escaping () -> Bool) async {
        for _ in 0..<100 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    private static func restore(_ defaults: UserDefaults, key: String, value: Any?) {
        if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    private static func check(_ condition: Bool, _ message: String) {
        if condition { passed += 1; print("✅ \(message)") } else { fail(message) }
    }

    private static func fail(_ message: String) {
        failed += 1
        failures.append(message)
        print("❌ \(message)")
    }
}
