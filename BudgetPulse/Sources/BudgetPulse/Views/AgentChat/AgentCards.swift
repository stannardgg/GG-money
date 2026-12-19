import SwiftUI

/// 回答气泡中内联渲染的结构化摘要卡片
struct AgentCardView: View {
    let card: AgentCard

    var body: some View {
        switch card.kind {
        case .budgetStatus(let summary):
            AgentBudgetStatusCard(summary: summary)
        case .expenseList(let title, let items, let total, let count):
            AgentExpenseListCard(title: title, items: items, total: total, count: count)
        case .categoryBreakdown(let monthKey, let total, let items):
            AgentBreakdownCard(monthKey: monthKey, total: total, items: items)
        case .monthlyComparison(let comparison):
            AgentComparisonCard(comparison: comparison)
        case .proposal(let draft):
            AgentProposalCard(cardID: card.id, draft: draft)
        }
    }
}

extension View {
    func agentCardStyle() -> some View {
        self
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Theme.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(Theme.stroke, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.03), radius: 6, y: 2)
    }
}

// MARK: - 预算状态卡片

struct AgentBudgetStatusCard: View {
    let summary: BudgetSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "gauge.with.dots.needle.50percent")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.brand)
                    Text("\(DateHelpers.cycleTitle(summary.monthKey)) 预算状态")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                Spacer()
                HStack(spacing: 3) {
                    Image(systemName: summary.status.symbolName).font(.system(size: 9, weight: .semibold))
                    Text(summary.status.label).font(.system(size: 10.5, weight: .semibold))
                }
                .foregroundStyle(summary.status.color)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(summary.status.color.opacity(0.14)))
            }

            if summary.totalLimit > 0 {
                HStack(alignment: .firstTextBaseline) {
                    Text(summary.remaining < 0 ? "已超支 \(Formatters.currency(-summary.remaining))" : "剩余 \(Formatters.currency(summary.remaining))")
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                        .foregroundStyle(summary.remaining < 0 ? Theme.danger : summary.status.color)
                        .monospacedDigit()
                    Spacer(minLength: 8)
                    Text("已用 \(Formatters.percent(summary.usagePercent))")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                ProgressBarView(value: summary.usageRatio, color: summary.status.color, height: 8)

                HStack(spacing: 6) {
                    infoItem(title: "总预算", value: Formatters.currency(summary.totalLimit))
                    infoItem(title: "已支出", value: Formatters.currency(summary.spent))
                    infoItem(title: "剩余天数", value: "\(summary.daysLeft) 天")
                }
                .padding(.top, 2)
            } else {
                Text("该月尚未设置总预算，可在「预算与设置」中填写。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .agentCardStyle()
    }

    private func infoItem(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 账单列表卡片

struct AgentExpenseListCard: View {
    let title: String
    let items: [ExpenseCardItem]
    let total: Decimal
    let count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: "list.bullet.rectangle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.brand)
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                if count > items.count {
                    Text("展示前 \(items.count) 笔")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }

            if items.isEmpty {
                Text("没有符合条件的账单记录。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            HStack(spacing: 9) {
                                CategoryIconBadge(symbolName: item.symbolName, colorHex: item.colorHex, size: 28)
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 4) {
                                        Text(item.note.isEmpty ? item.categoryName : item.note)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .lineLimit(1)
                                        if !item.countsTowardBudget {
                                            PillTag(text: "不计入预算", color: .secondary)
                                        }
                                    }
                                    Text("\(item.categoryName) · \(DateHelpers.friendlyDay(item.occurredAt)) \(DateHelpers.timeString(item.occurredAt))")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Text("-\(Formatters.currency(item.amount))")
                                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                            }
                            .padding(.vertical, 6)
                            if index < items.count - 1 {
                                Divider().opacity(0.5)
                            }
                        }
                    }
                }
                .frame(maxHeight: items.count > 5 ? 210 : nil)
                .fixedSize(horizontal: false, vertical: true)

                Divider().opacity(0.6)
                HStack {
                    Text("合计（匹配 \(count) 笔）")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(Formatters.currency(total))
                        .font(.system(size: 13.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
            }
        }
        .agentCardStyle()
    }
}

// MARK: - 分类构成卡片

struct AgentBreakdownCard: View {
    let monthKey: String
    let total: Decimal
    let items: [CategorySpending]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "chart.pie.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.gold)
                Text("分类构成 · \(DateHelpers.cycleTitle(monthKey))")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Text("共 \(Formatters.currency(total))")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }

            if items.isEmpty {
                Text("该月暂无计入预算的开支记录。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 9) {
                    ForEach(Array(items.prefix(6).enumerated()), id: \.element.id) { index, item in
                        HStack(spacing: 8) {
                            Circle().fill(Color(hex: item.colorHex)).frame(width: 7, height: 7)
                            Text(item.name)
                                .font(.system(size: 12, weight: .medium))
                                .frame(width: 62, alignment: .leading)
                                .lineLimit(1)
                            ProgressBarView(value: item.share, color: Color(hex: item.colorHex), height: 6)
                                .frame(maxWidth: .infinity)
                            Text(Formatters.currency(item.amount))
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .frame(width: 78, alignment: .trailing)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            Text(Formatters.percent(item.share * 100, digits: 0))
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .frame(width: 34, alignment: .trailing)
                        }
                    }
                }
                if items.count > 6 {
                    Text("另有 \(items.count - 6) 个分类合计 \(Formatters.currency(items.dropFirst(6).reduce(Decimal.zero) { $0 + $1.amount }))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .agentCardStyle()
    }
}

// MARK: - 月度对比卡片

struct AgentComparisonCard: View {
    let comparison: MonthComparison

    var body: some View {
        let isUp = comparison.changeAmount > 0
        let changeColor: Color = isUp ? Theme.danger : (comparison.changeAmount < 0 ? Theme.brand : .secondary)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.left.arrow.right.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.brand)
                Text("月度对比")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                if let percent = comparison.changePercent {
                    HStack(spacing: 3) {
                        Image(systemName: isUp ? "arrow.up.right" : (comparison.changeAmount < 0 ? "arrow.down.right" : "minus"))
                            .font(.system(size: 9, weight: .bold))
                        Text(Formatters.signedPercent(percent))
                            .font(.system(size: 11, weight: .bold))
                            .monospacedDigit()
                    }
                    .foregroundStyle(changeColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(changeColor.opacity(0.13)))
                }
            }

            HStack(spacing: 10) {
                monthBox(title: DateHelpers.monthTitle(comparison.monthA), amount: comparison.totalA, highlight: false)
                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
                monthBox(title: DateHelpers.monthTitle(comparison.monthB), amount: comparison.totalB, highlight: true)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(comparison.changeAmount > 0 ? "多花" : (comparison.changeAmount < 0 ? "少花" : "持平"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                if comparison.changeAmount != 0 {
                    Text(Formatters.currency(abs(comparison.changeAmount)))
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(changeColor)
                        .monospacedDigit()
                }
                Spacer()
            }

            if !comparison.topChanges.isEmpty {
                Divider().opacity(0.6)
                Text("变化最大的分类")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                VStack(spacing: 6) {
                    ForEach(comparison.topChanges) { item in
                        HStack(spacing: 6) {
                            Text(item.categoryName)
                                .font(.system(size: 12, weight: .medium))
                            Text("\(Formatters.currencyCompact(item.amountA)) → \(Formatters.currencyCompact(item.amountB))")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            Spacer(minLength: 4)
                            Text(Formatters.signedCurrency(item.change))
                                .font(.system(size: 12, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(item.change > 0 ? Theme.danger : (item.change < 0 ? Theme.brand : .secondary))
                        }
                    }
                }
            }
        }
        .agentCardStyle()
    }

    private func monthBox(title: String, amount: Decimal, highlight: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
            Text(Formatters.currency(amount))
                .font(.system(size: 15.5, weight: .bold, design: .rounded))
                .foregroundStyle(highlight ? Theme.brand : .primary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(highlight ? Theme.brand.opacity(0.09) : Theme.subtleFill.opacity(0.7))
        )
    }
}

// MARK: - 待确认记账草稿卡片

struct AgentProposalCard: View {
    @Environment(AppModel.self) private var model
    private var categories: [Category] { model.allCategoriesSorted }
    let cardID: UUID
    let draft: ExpenseDraft

    private var category: Category? {
        categories.first(where: { $0.name == draft.categoryName })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "doc.badge.plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(draft.isConfirmed ? Theme.brand : Theme.gold)
                Text("待确认记账草稿")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                PillTag(text: draft.isConfirmed ? "已记账" : "需确认", color: draft.isConfirmed ? Theme.brand : Theme.gold)
            }

            HStack(spacing: 10) {
                CategoryIconBadge(symbolName: category?.symbolName ?? "tag.fill", colorHex: category?.colorHex ?? "#12A67F", size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(draft.categoryName)
                        .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                    if !draft.note.isEmpty {
                        Text(draft.note)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Text("发生时间：\(DateHelpers.friendlyDay(draft.occurredAt)) \(DateHelpers.timeString(draft.occurredAt))")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 6)
                Text(Formatters.currency(draft.amount))
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                    .foregroundStyle(draft.isConfirmed ? Theme.brand : .primary)
                    .monospacedDigit()
            }

            if let error = draft.errorMessage {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(error)
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.danger)
            }

            if !draft.isConfirmed {
                Text("草稿尚未写入账本；点击「确认记账」后才会保存并实时扣减本月预算。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button("忽略") {
                        model.agent.dismissProposal(cardID: cardID)
                    }
                    .buttonStyle(SecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
                    Spacer()
                    Button {
                        model.agent.confirmProposal(cardID: cardID)
                    } label: {
                        Label("确认记账", systemImage: "checkmark.circle.fill")
                    }
                    .buttonStyle(PrimaryButtonStyle(color: Theme.brand, horizontalPadding: 14, verticalPadding: 6))
                }
            }
        }
        .agentCardStyle()
    }
}
