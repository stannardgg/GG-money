import Foundation

// MARK: - 对话与卡片模型

enum ChatRole {
    case user
    case assistant
}

struct ToolActivityRecord: Identifiable, Equatable {
    let id = UUID()
    let toolName: String
    let title: String
    let summary: String
    let isError: Bool
}

struct ExpenseCardItem: Identifiable, Hashable {
    let id: UUID
    let occurredAt: Date
    let categoryName: String
    let symbolName: String
    let colorHex: String
    let amount: Decimal
    let note: String
    let tags: [String]
    let countsTowardBudget: Bool
}

/// 待用户确认的记账草稿（propose_record_expense 工具产物，未写入账本）
struct ExpenseDraft: Identifiable, Equatable {
    let id: UUID
    var amount: Decimal
    var categoryName: String
    var note: String
    var occurredAt: Date
    var isConfirmed: Bool = false
    var errorMessage: String? = nil
}

/// 回答气泡中内联渲染的结构化摘要卡片
struct AgentCard: Identifiable {
    let id: UUID
    var kind: Kind

    enum Kind {
        case budgetStatus(BudgetSummary)
        case expenseList(title: String, items: [ExpenseCardItem], total: Decimal, count: Int)
        case categoryBreakdown(monthKey: String, total: Decimal, items: [CategorySpending])
        case monthlyComparison(MonthComparison)
        case proposal(ExpenseDraft)
    }

    init(id: UUID = UUID(), kind: Kind) {
        self.id = id
        self.kind = kind
    }
}

struct ChatMessage: Identifiable {
    let id: UUID
    var role: ChatRole
    var text: String
    var cards: [AgentCard] = []
    var activities: [ToolActivityRecord] = []
    var isStreaming: Bool = false
    var engineTag: String? = nil
    var errorText: String? = nil
    let createdAt: Date = Date()

    init(
        id: UUID = UUID(),
        role: ChatRole,
        text: String,
        cards: [AgentCard] = [],
        activities: [ToolActivityRecord] = [],
        isStreaming: Bool = false,
        engineTag: String? = nil,
        errorText: String? = nil
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.cards = cards
        self.activities = activities
        self.isStreaming = isStreaming
        self.engineTag = engineTag
        self.errorText = errorText
    }
}

/// 快捷提问 Chips
enum AgentQuickPrompts {
    static let all: [String] = [
        "这个月还剩多少预算？",
        "哪类额外开支花得最多？",
        "帮我查一下最近 5 笔大额消费",
        "对比一下上个月，我这个月额外开支涨了多少？",
        "帮我记一笔：咖啡 32"
    ]
}
