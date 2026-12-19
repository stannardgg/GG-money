import Foundation
import SwiftUI

// MARK: - 预算状态

enum BudgetStatus: String {
    case healthy   // 剩余 > 30%
    case warning   // 剩余 10% ~ 30%
    case danger    // 剩余 < 10%
    case over      // 已超支
    case unset     // 尚未设置预算

    var label: String {
        switch self {
        case .healthy: return "预算健康"
        case .warning: return "注意节奏"
        case .danger: return "临近上限"
        case .over: return "已超支"
        case .unset: return "未设预算"
        }
    }

    var colorHex: String {
        switch self {
        case .healthy: return "#1FA873"
        case .warning: return "#E5A00D"
        case .danger: return "#E5701A"
        case .over: return "#E0484D"
        case .unset: return "#8E8E93"
        }
    }

    var color: Color { Color(hex: colorHex) }

    var symbolName: String {
        switch self {
        case .healthy: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.circle.fill"
        case .danger: return "exclamationmark.triangle.fill"
        case .over: return "flame.fill"
        case .unset: return "questionmark.circle.fill"
        }
    }
}

// MARK: - 某分类的消费统计（用于占比 / 明细查询）

struct CategorySpending: Identifiable, Hashable {
    let id: UUID
    let name: String
    let symbolName: String
    let colorHex: String
    let amount: Decimal
    let count: Int
    let share: Double
    let isArchived: Bool
}

// MARK: - 月度预算总览（非持久化 DTO）

struct BudgetSummary {
    let monthKey: String
    let totalLimit: Decimal
    let spent: Decimal
    let remaining: Decimal
    let todaySpent: Decimal
    let weekSpent: Decimal
    let daysLeft: Int
    let daysInMonth: Int
    let daysPassed: Int
    let countedExpenseCount: Int
    let status: BudgetStatus

    /// 已使用比例（0 ~ 1，超支时封顶 1，供进度条绘制）
    var usageRatio: Double {
        guard totalLimit > 0 else { return spent > 0 ? 1 : 0 }
        return min(max(spent.doubleValue / totalLimit.doubleValue, 0), 1)
    }

    /// 已使用百分比（可超过 100）
    var usagePercent: Double {
        guard totalLimit > 0 else { return spent > 0 ? 100 : 0 }
        return spent.doubleValue / totalLimit.doubleValue * 100
    }

    var remainingRatio: Double {
        guard totalLimit > 0 else { return 0 }
        return remaining.doubleValue / totalLimit.doubleValue
    }

    var isOverBudget: Bool { totalLimit > 0 && spent > totalLimit }
}

// MARK: - 燃尽图数据点

struct BurndownPoint: Identifiable, Hashable {
    let id: Int          // day of month
    let day: Int
    let date: Date
    let actual: Double?  // 截至当日的累计实际支出（未来日期为 nil）
    let ideal: Double    // 理想匀速累计支出线
}

// MARK: - 多口径时间聚合

enum SpendingRange: String, CaseIterable, Identifiable {
    case month = "本月"
    case threeMonths = "近3月"
    case year = "全年"

    var id: String { rawValue }
}

struct TimeBucket: Identifiable, Hashable {
    let id: String
    let start: Date
    let label: String
    let amount: Double
    let count: Int
    let isWeekend: Bool
}

struct MonthTrendPoint: Identifiable, Hashable {
    let id: String
    let monthKey: String
    let label: String
    let spent: Double
    let limit: Double?   // 无预算记录时为 nil
    let achievementRate: Double?  // 预算达成率 = 已支出 / 预算上限
    let isCurrentMonth: Bool
    let isOverBudget: Bool
}

struct MonthComparison {
    let monthA: String
    let monthB: String
    let totalA: Decimal
    let totalB: Decimal
    let changeAmount: Decimal       // B - A
    let changePercent: Double?      // (B - A) / A * 100
    let topChanges: [CategoryChange]
    let direction: String           // "up" / "down" / "flat"

    struct CategoryChange: Identifiable, Hashable {
        let id: String
        let categoryName: String
        let amountA: Decimal
        let amountB: Decimal
        let change: Decimal
    }
}
