import SwiftUI

/// 菜单栏点击后展开的快速记账弹窗（宽 320pt）：
/// 顶部本月剩余预算 + 进度条；中部金额 / 分类网格 / 备注 / 记一笔；底部今日最近 3 条 + 主窗口 / AI 快捷入口。
struct QuickAddPopoverView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    private var categories: [Category] { model.allCategoriesSorted }
    private var budgets: [MonthlyBudget] { model.allBudgets }
    private var expenses: [Expense] { model.allExpensesSorted }

    @AppStorage("bp.lastCategoryID") private var lastCategoryID: String = ""
    @BPState private var amountText: String = ""
    @BPState private var noteText: String = ""
    @BPState private var selectedCategoryID: UUID?
    @BPState private var flashMessage: String?
    @BPState private var flashIsError = false
    @BPState private var flashWorkItem: DispatchWorkItem?
    @FocusState private var amountFocused: Bool

    private var activeCategories: [Category] { categories.filter { !$0.isArchived } }

    var body: some View {
        let now = model.now
        let startDay = model.monthStartDay
        let monthKey = model.currentMonthKey
        let summary = BudgetService.summary(
            monthKey: monthKey,
            budgets: budgets,
            expenses: expenses,
            categories: categories,
            now: now
        )
        let todayExpenses = expenses.filter { DateHelpers.calendar.isDate($0.occurredAt, inSameDayAs: now) }

        VStack(spacing: 0) {
            budgetHeader(summary, startDay: startDay)
            Divider().opacity(0.5)
            quickAddForm(activeCategories)
            Divider().opacity(0.5)
            todaySection(todayExpenses)
            Divider().opacity(0.5)
            footer
        }
        .frame(width: 320)
        .background(Theme.cardBackground)
        .onAppear {
            restoreSelection()
            focusAmount()
        }
    }

    // MARK: - 顶部预算区

    @ViewBuilder
    private func budgetHeader(_ summary: BudgetSummary, startDay: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(DateHelpers.cycleTitle(summary.monthKey, startDay: startDay)) · 本月剩余预算")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    if summary.totalLimit > 0 {
                        Text(Formatters.currency(summary.remaining))
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                            .foregroundStyle(summary.remaining < 0 ? Theme.danger : summary.status.color)
                            .contentTransition(.numericText())
                    } else {
                        HStack(spacing: 8) {
                            Text("尚未设置预算")
                                .font(.system(size: 20, weight: .bold, design: .rounded))
                                .foregroundStyle(.secondary)
                            Button("去设置") {
                                openMain(.settings)
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.brand)
                        }
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: 4) {
                        Image(systemName: summary.status.symbolName)
                            .font(.system(size: 10, weight: .semibold))
                        Text(summary.status.label)
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(summary.status.color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(summary.status.color.opacity(0.13)))

                    if summary.totalLimit > 0 {
                        Text("已用 \(Formatters.percent(summary.usagePercent, digits: 0))")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }

            if summary.totalLimit > 0 {
                ProgressBarView(value: summary.usageRatio, color: summary.status.color, height: 7)
                HStack {
                    Text("已支出 \(Formatters.currency(summary.spent)) / \(Formatters.currency(summary.totalLimit))")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer(minLength: 4)
                    if summary.daysLeft > 0 {
                        Text("本月还剩 \(summary.daysLeft) 天")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    } else {
                        Text("本月已结束")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("设置月度总预算后，即可实时查看本月剩余额度")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
    }

    // MARK: - 快速记账表单

    @ViewBuilder
    private func quickAddForm(_ active: [Category]) -> some View {
        VStack(spacing: 9) {
            HStack(spacing: 6) {
                Text("¥")
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                TextField("0.00（也可直接输入：咖啡 32）", text: $amountText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 21, weight: .semibold, design: .rounded))
                    .focused($amountFocused)
                    .onSubmit { submit() }
                if !amountText.isEmpty {
                    IconActionButton(symbolName: "xmark.circle.fill", help: "清空") {
                        amountText = ""
                        focusAmount()
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Theme.subtleFill))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(amountFocused ? Theme.brand.opacity(0.55) : Color.clear, lineWidth: 1.5)
            )

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(active) { category in
                    categoryButton(category)
                }
            }

            HStack(spacing: 8) {
                TextField("备注（可选，如 加班打车 #可报销）", text: $noteText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.subtleFill))
                    .onSubmit { submit() }

                Button {
                    submit()
                } label: {
                    Text(flashMessage ?? "记一笔 ↵")
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .buttonStyle(PrimaryButtonStyle(color: flashIsError ? Theme.danger : Theme.brand, horizontalPadding: 12, verticalPadding: 8))
                .fixedSize()
            }
        }
        .padding(16)
    }

    private func categoryButton(_ category: Category) -> some View {
        let isSelected = selectedCategoryID == category.id
        let color = Color(hex: category.colorHex)
        return Button {
            selectedCategoryID = category.id
            lastCategoryID = category.id.uuidString
        } label: {
            VStack(spacing: 3) {
                Image(systemName: category.symbolName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(color)
                Text(category.name)
                    .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? color.opacity(0.14) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isSelected ? color.opacity(0.7) : Theme.stroke, lineWidth: isSelected ? 1.5 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 今日最近记录

    @ViewBuilder
    private func todaySection(_ todayExpenses: [Expense]) -> some View {
        let todayTotal = todayExpenses.filter(\.countsTowardBudget).reduce(Decimal.zero) { $0 + $1.amount }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("今日记录")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if todayTotal > 0 {
                    Text("今日已记 \(Formatters.currency(todayTotal))")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            if todayExpenses.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "cup.and.saucer")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                    Text("今天还没有记账，从第一笔开始吧")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 3)
            } else {
                ForEach(Array(todayExpenses.prefix(3)), id: \.id) { expense in
                    HStack(spacing: 8) {
                        CategoryIconBadge(symbolName: expense.symbolName, colorHex: expense.colorHex, size: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(expense.note.isEmpty ? expense.categoryName : expense.note)
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(1)
                            Text("\(expense.categoryName) · \(DateHelpers.timeString(expense.occurredAt))")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Text(Formatters.currency(expense.amount))
                            .font(.system(size: 12.5, weight: .semibold))
                            .monospacedDigit()
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - 底部入口

    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                openMain(.dashboard)
            } label: {
                Label("打开主窗口", systemImage: "macwindow")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryButtonStyle(horizontalPadding: 10, verticalPadding: 8))

            Button {
                openMain(.agent)
            } label: {
                Label("问问 AI", systemImage: "sparkles")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle(color: Theme.brand, horizontalPadding: 10, verticalPadding: 8))
        }
        .padding(14)
    }

    // MARK: - 行为

    private func restoreSelection() {
        if let current = selectedCategoryID, activeCategories.contains(where: { $0.id == current }) { return }
        if let saved = UUID(uuidString: lastCategoryID), activeCategories.contains(where: { $0.id == saved }) {
            selectedCategoryID = saved
        } else {
            selectedCategoryID = activeCategories.first?.id
        }
    }

    private func focusAmount() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            amountFocused = true
        }
    }

    private func submit() {
        let active = activeCategories
        guard let input = resolveInput(active: active) else {
            showFlash("请输入有效金额，如 32 或 咖啡 32", isError: true)
            return
        }
        guard let category = input.category else {
            showFlash("请先选择分类", isError: true)
            return
        }
        guard model.repo.addExpense(
            amount: input.amount,
            category: category,
            occurredAt: input.occurredAt,
            note: input.note,
            tags: input.tags,
            countsTowardBudget: true
        ) != nil else {
            showFlash("金额必须大于 0", isError: true)
            return
        }
        model.bump()
        amountText = ""
        noteText = ""
        showFlash("已记入 \(category.name) \(Formatters.currency(input.amount))", isError: false)
        focusAmount()
    }

    private func showFlash(_ message: String, isError: Bool) {
        flashWorkItem?.cancel()
        flashMessage = message
        flashIsError = isError
        let work = DispatchWorkItem {
            flashMessage = nil
            flashIsError = false
        }
        flashWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (isError ? 2.2 : 1.6), execute: work)
    }

    private func resolveInput(active: [Category]) -> (amount: Decimal, category: Category?, note: String, tags: [String], occurredAt: Date)? {
        let raw = amountText
            .replacingOccurrences(of: "¥", with: "")
            .replacingOccurrences(of: "￥", with: "")
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let selected = active.first(where: { $0.id == selectedCategoryID }) ?? active.first

        if let direct = Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX")), direct > 0 {
            let extracted = QuickInputParser.extractTags(from: noteText)
            return (direct.rounded(2), selected, extracted.note, extracted.tags, Date())
        }

        // 智能解析：金额框内直接输入「咖啡 32」或「打车 45.5 加班」
        let combined = (amountText + " " + noteText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = QuickInputParser.parse(combined, categories: active, now: Date()), parsed.amount > 0 else { return nil }
        let category = active.first(where: { $0.id == parsed.categoryID }) ?? selected
        return (parsed.amount, category, parsed.note, parsed.tags, parsed.occurredAt)
    }

    private func openMain(_ section: SidebarSection) {
        model.selectedSection = section
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}
