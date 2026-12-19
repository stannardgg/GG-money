import Foundation

/// 菜单栏显示模式
enum MenuBarDisplayMode: String, CaseIterable, Identifiable {
    case remaining
    case percent
    case iconOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .remaining: return "剩余金额"
        case .percent: return "剩余百分比"
        case .iconOnly: return "仅图标"
        }
    }

    var description: String {
        switch self {
        case .remaining: return "在状态栏显示本月剩余预算金额，如 ¥1,420"
        case .percent: return "显示剩余预算占总额的百分比，如 剩 72%"
        case .iconOnly: return "只显示应用图标，状态颜色通过角标圆点提示"
        }
    }
}

/// 侧边栏导航
enum SidebarSection: String, CaseIterable, Identifiable {
    case dashboard
    case transactions
    case analytics
    case agent
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dashboard: return "本月概览"
        case .transactions: return "账单明细"
        case .analytics: return "统计分析"
        case .agent: return "AI 财务助手"
        case .settings: return "预算与设置"
        }
    }

    var symbolName: String {
        switch self {
        case .dashboard: return "square.grid.2x2.fill"
        case .transactions: return "list.bullet.rectangle.fill"
        case .analytics: return "chart.pie.fill"
        case .agent: return "sparkles"
        case .settings: return "slider.horizontal.3"
        }
    }

    var tintHex: String {
        switch self {
        case .dashboard: return "#12A67F"
        case .transactions: return "#0A84FF"
        case .analytics: return "#E0A93B"
        case .agent: return "#BF5AF2"
        case .settings: return "#8E8E93"
        }
    }
}
