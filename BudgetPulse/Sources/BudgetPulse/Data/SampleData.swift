import Foundation

/// 确定性的示例账单生成器（按月份种子生成，保证视觉一致、覆盖本月及前 5 个月，便于体验统计图表）。
enum SampleData {

    struct Entry {
        let day: Int
        let occurredAt: Date
        let categoryName: String
        let amount: Decimal
        let note: String
        let tags: [String]
        let countsTowardBudget: Bool
    }

    struct MonthBudgetTemplate {
        let monthKey: String
        let totalLimit: Decimal
    }

    private struct Slot {
        let category: String
        let notes: [String]
        let cents: ClosedRange<Int>
        let tags: [String]
        let counts: Bool
    }

    private static let plan: [Slot] = [
        Slot(category: "餐饮零食", notes: ["咖啡"], cents: 2800...3800, tags: ["日常"], counts: true),
        Slot(category: "餐饮零食", notes: ["外卖午餐"], cents: 3200...4800, tags: [], counts: true),
        Slot(category: "餐饮零食", notes: ["奶茶"], cents: 1600...2400, tags: ["冲动消费"], counts: true),
        Slot(category: "交通出行", notes: ["打车"], cents: 2400...4600, tags: ["可报销"], counts: true),
        Slot(category: "数码订阅", notes: ["iCloud 订阅"], cents: 2100...2100, tags: ["固定订阅"], counts: true),
        Slot(category: "餐饮零食", notes: ["便利店零食"], cents: 1200...2800, tags: [], counts: true),
        Slot(category: "购物娱乐", notes: ["日用品补货"], cents: 4500...11000, tags: [], counts: true),
        Slot(category: "餐饮零食", notes: ["早餐"], cents: 1000...1800, tags: [], counts: true),
        Slot(category: "交通出行", notes: ["地铁"], cents: 400...800, tags: [], counts: true),
        Slot(category: "社交聚餐", notes: ["朋友聚餐"], cents: 16000...26800, tags: ["社交"], counts: true),
        Slot(category: "餐饮零食", notes: ["水果"], cents: 2000...3400, tags: [], counts: true),
        Slot(category: "数码订阅", notes: ["视频会员续费"], cents: 2500...2500, tags: ["固定订阅"], counts: true),
        Slot(category: "购物娱乐", notes: ["电影票"], cents: 4500...6800, tags: ["周末"], counts: true),
        Slot(category: "餐饮零食", notes: ["外卖晚餐"], cents: 3400...5600, tags: [], counts: true),
        Slot(category: "交通出行", notes: ["共享单车"], cents: 200...500, tags: [], counts: true),
        Slot(category: "其他额外", notes: ["冲动消费"], cents: 5900...19900, tags: ["冲动消费"], counts: true),
        Slot(category: "购物娱乐", notes: ["换季衣服"], cents: 19900...39900, tags: [], counts: true),
        Slot(category: "餐饮零食", notes: ["咖啡"], cents: 2800...3800, tags: ["日常"], counts: true),
        Slot(category: "社交聚餐", notes: ["火锅"], cents: 18800...29800, tags: ["社交"], counts: true),
        Slot(category: "交通出行", notes: ["高铁票"], cents: 16500...24500, tags: ["出行"], counts: true),
        Slot(category: "数码订阅", notes: ["AI 工具订阅"], cents: 14500...14500, tags: ["固定订阅"], counts: true),
        Slot(category: "其他额外", notes: ["临时买书"], cents: 4200...8800, tags: ["学习"], counts: true),
        Slot(category: "餐饮零食", notes: ["下午茶"], cents: 2200...3600, tags: [], counts: true),
        Slot(category: "购物娱乐", notes: ["游戏充值"], cents: 6800...12800, tags: ["娱乐"], counts: true),
        Slot(category: "购物娱乐", notes: ["数码配件"], cents: 9900...25900, tags: [], counts: true),
        Slot(category: "其他额外", notes: ["人情礼金"], cents: 20000...30000, tags: ["人情"], counts: true),
        Slot(category: "交通出行", notes: ["打车"], cents: 2600...5200, tags: ["可报销"], counts: true),
        Slot(category: "餐饮零食", notes: ["周末早午餐"], cents: 4500...7800, tags: ["周末"], counts: true)
    ]

    private static let monthlyTotals: [Decimal] = [3600, 3800, 4200, 3500, 3900, 4000]

    /// 生成 [月份数-1 ... 0] 的预算模板，最后一个是当前月。
    static func budgetTemplates(now: Date, months: Int = 6) -> [MonthBudgetTemplate] {
        let currentKey = DateHelpers.monthKey(for: now, startDay: 1)
        var result: [MonthBudgetTemplate] = []
        for offset in stride(from: -(months - 1), through: 0, by: 1) {
            let key = DateHelpers.shiftMonthKey(currentKey, by: offset)
            let totalIndex = min(max(offset + (months - 1), 0), monthlyTotals.count - 1)
            result.append(
                MonthBudgetTemplate(
                    monthKey: key,
                    totalLimit: monthlyTotals[totalIndex]
                )
            )
        }
        return result
    }

    static func entries(monthKey: String, maxDay: Int, now: Date) -> [Entry] {
        let parts = monthKey.split(separator: "-").compactMap { Int($0) }
        let year = parts.first ?? 2026
        let month = parts.count > 1 ? parts[1] : 1
        var seed = UInt64(year * 100 + month) &* 6364136223846793005 &+ 1442695040888963407
        func next() -> UInt64 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return seed >> 33
        }

        let interval = DateHelpers.monthInterval(forMonthKey: monthKey, startDay: 1)
        let cal = DateHelpers.calendar
        let count = plan.count
        var entries: [Entry] = []
        for (index, slot) in plan.enumerated() {
            // 将计划均匀铺满 1...maxDay，并加入少量随机抖动
            let base = Double(index + 1) / Double(count + 1) * Double(maxDay)
            let jitter = (Double(next() % 1000) / 1000.0 - 0.5) * 1.2
            let day = min(maxDay, max(1, Int((base + jitter).rounded())))
            let span = slot.cents.upperBound - slot.cents.lowerBound
            let cents = slot.cents.lowerBound + Int(next() % UInt64(span + 1))
            let note = slot.notes[Int(next() % UInt64(slot.notes.count))]
            let hour = 8 + Int(next() % 14)
            let minute = Int(next() % 60)
            var date = cal.date(byAdding: .day, value: day - 1, to: interval.start) ?? now
            date = cal.date(byAdding: .hour, value: hour, to: date) ?? date
            date = cal.date(byAdding: .minute, value: minute, to: date) ?? date
            let amount = Decimal(cents) / Decimal(100)
            entries.append(
                Entry(
                    day: day,
                    occurredAt: date,
                    categoryName: slot.category,
                    amount: amount,
                    note: note,
                    tags: slot.tags,
                    countsTowardBudget: slot.counts
                )
            )
        }
        entries.sort { $0.day < $1.day }
        return entries
    }
}
