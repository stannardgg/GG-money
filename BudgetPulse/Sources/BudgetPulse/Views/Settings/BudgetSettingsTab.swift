import SwiftUI

/// 预算与分类：月度总预算编辑（可切换月份）、分类管理（新增 / 编辑 / 排序 / 归档 / 删除）。
struct BudgetSettingsTab: View {
    @Environment(AppModel.self) private var model
    private var budgets: [MonthlyBudget] { model.allBudgets }
    private var categories: [Category] { model.allCategoriesSorted }
    private var expenses: [Expense] { model.allExpensesSorted }

    @BPState private var editingMonthKey: String = DateHelpers.monthKey(for: Date())
    @BPState private var totalLimitText: String = ""
    @BPState private var totalFlash: String?
    @BPState private var showCategoryEditor = false
    @BPState private var editingCategory: Category?
    @BPState private var categoryAlert: TransactionAlert?
    @BPState private var initialized = false

    private var currentKey: String { model.currentMonthKey }

    var body: some View {
        let summary = BudgetService.summary(
            monthKey: editingMonthKey,
            budgets: budgets,
            expenses: expenses,
            categories: categories,
            now: model.now
        )
        let budget = BudgetService.canonicalBudget(for: editingMonthKey, in: budgets)

        VStack(alignment: .leading, spacing: 16) {
            monthNavigator(summary)
            totalBudgetCard(summary)
            categoryManagementCard
        }
        .onAppear {
            if !initialized {
                initialized = true
                editingMonthKey = currentKey
            }
            syncFields()
        }
        .onChange(of: editingMonthKey) { _, _ in
            totalFlash = nil
            syncFields()
        }
        .onChange(of: model.currentMonthKey) { _, newKey in
            if editingMonthKey != newKey { syncFields() }
        }
        .onChange(of: model.monthStartDay) { _, _ in
            editingMonthKey = model.currentMonthKey
            syncFields()
        }
        .onChange(of: budget?.updatedAt) { _, _ in
            syncFields()
        }
        .onChange(of: categories.count) { _, _ in
            syncFields()
        }
        .sheet(isPresented: $showCategoryEditor) {
            CategoryEditorView(category: editingCategory)
        }
        .alert(item: $categoryAlert) { info in
            Alert(title: Text(info.title), message: Text(info.message), dismissButton: .default(Text("好")))
        }
    }

    // MARK: - 月份导航

    private func monthNavigator(_ summary: BudgetSummary) -> some View {
        HStack(spacing: 10) {
            Button {
                editingMonthKey = DateHelpers.shiftMonthKey(editingMonthKey, by: -1)
            } label: {
                Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold)).frame(width: 26, height: 26)
            }
            .buttonStyle(SecondaryButtonStyle(horizontalPadding: 6, verticalPadding: 5))
            .help("上一个月")

            Text(DateHelpers.monthTitle(editingMonthKey))
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .frame(minWidth: 108)
                .multilineTextAlignment(.center)

            Button {
                editingMonthKey = DateHelpers.shiftMonthKey(editingMonthKey, by: 1)
            } label: {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).frame(width: 26, height: 26)
            }
            .buttonStyle(SecondaryButtonStyle(horizontalPadding: 6, verticalPadding: 5))
            .help("下一个月")

            if editingMonthKey != currentKey {
                Button("回到本月") {
                    editingMonthKey = currentKey
                }
                .buttonStyle(SecondaryButtonStyle(horizontalPadding: 10, verticalPadding: 5))
                if editingMonthKey > currentKey {
                    PillTag(text: "未来月份 · 可提前规划", color: Theme.gold)
                } else {
                    PillTag(text: "历史月份", color: .secondary)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 5) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Theme.brand)
                Text("每月 \(model.monthStartDay) 号 00:00 自动重置；新周期自动沿用上月预算，不结转余额")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 月度总预算

    private func totalBudgetCard(_ summary: BudgetSummary) -> some View {
        let rangeText = DateHelpers.cycleRangeText(forMonthKey: editingMonthKey, startDay: model.monthStartDay)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                CardTitle(
                    title: "月度额外总预算",
                    subtitle: "\(DateHelpers.monthTitle(editingMonthKey)) · 周期 \(rangeText)",
                    symbolName: "target",
                    tint: Theme.brand
                )
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    Text("每月起始日")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Picker("每月起始日", selection: Binding(
                        get: { model.monthStartDay },
                        set: { model.monthStartDay = $0 }
                    )) {
                        ForEach(1...31, id: \.self) { day in
                            Text("每月 \(day) 号").tag(day)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 98)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.subtleFill))
            }

            HStack(spacing: 10) {
                HStack(spacing: 5) {
                    Text("¥")
                        .font(.system(size: 19, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                    TextField("例如 4000", text: $totalLimitText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                        .frame(width: 140)
                        .onSubmit { saveTotalLimit() }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Theme.subtleFill))

                Button("保存总预算") { saveTotalLimit() }
                    .buttonStyle(PrimaryButtonStyle())

                if let totalFlash {
                    Text(totalFlash)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.brand)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 12) {
                miniStat(title: "总预算", value: summary.totalLimit > 0 ? Formatters.currency(summary.totalLimit) : "未设置", tint: .primary)
                miniStat(title: "已支出", value: Formatters.currency(summary.spent), tint: .primary)
                miniStat(title: "剩余预算", value: summary.totalLimit > 0 ? Formatters.currency(summary.remaining) : "—", tint: summary.remaining < 0 ? Theme.danger : summary.status.color)
                miniStat(title: "状态", value: summary.status.label, tint: summary.status.color)
            }
            .padding(.vertical, 2)

            if editingMonthKey != currentKey {
                Divider().opacity(0.6)
                HStack(spacing: 8) {
                    Text("快速套用模板：")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Button("沿用上月月度预算") {
                        let previous = DateHelpers.shiftMonthKey(editingMonthKey, by: -1)
                        model.repo.copyBudgetTemplate(from: previous, to: editingMonthKey)
                        model.bump()
                        totalFlash = "已沿用 \(DateHelpers.monthTitle(previous)) 的月度预算"
                    }
                    .buttonStyle(SecondaryButtonStyle(horizontalPadding: 10, verticalPadding: 5))

                    if editingMonthKey != DateHelpers.shiftMonthKey(currentKey, by: 1) {
                        Button("用本月预算覆盖") {
                            model.repo.copyBudgetTemplate(from: currentKey, to: editingMonthKey)
                            model.bump()
                            totalFlash = "已用本月预算覆盖"
                        }
                        .buttonStyle(SecondaryButtonStyle(horizontalPadding: 10, verticalPadding: 5))
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .cardStyle()
    }

    private func miniStat(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .foregroundStyle(tint)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 分类管理

    private var categoryManagementCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                CardTitle(
                    title: "分类管理",
                    subtitle: "预置 6 类常见额外开支 · 支持新增、编辑、排序与归档",
                    symbolName: "square.grid.2x2.fill",
                    tint: Color(hex: "#0A84FF")
                )
                Button {
                    editingCategory = nil
                    showCategoryEditor = true
                } label: {
                    Label("新增分类", systemImage: "plus")
                }
                .buttonStyle(PrimaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
            }

            VStack(spacing: 0) {
                ForEach(Array(categories.enumerated()), id: \.element.id) { index, category in
                    categoryRow(category, index: index, total: categories.count)
                    if index < categories.count - 1 {
                        Divider().opacity(0.55).padding(.leading, 42)
                    }
                }
            }

            Text("归档后的分类不再出现在记账选择器中，但历史账单与统计不受影响；仅当分类下没有历史账单时才允许删除。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle()
    }

    private func categoryRow(_ category: Category, index: Int, total: Int) -> some View {
        let expenseCount = (category.expenses ?? []).count
        return HStack(spacing: 10) {
            CategoryIconBadge(symbolName: category.symbolName, colorHex: category.colorHex, size: 30)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(category.name)
                        .font(.system(size: 13, weight: .semibold))
                    if category.isArchived {
                        PillTag(text: "已归档", color: .secondary)
                    }
                }
                Text("\(expenseCount) 笔历史账单 · 图标 \(category.symbolName)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            HStack(spacing: 2) {
                IconActionButton(symbolName: "arrow.up", help: "上移") {
                    model.repo.moveCategory(category, direction: -1)
                    model.bump()
                    syncFields()
                }
                .disabled(index == 0)
                .opacity(index == 0 ? 0.3 : 1)
                IconActionButton(symbolName: "arrow.down", help: "下移") {
                    model.repo.moveCategory(category, direction: 1)
                    model.bump()
                    syncFields()
                }
                .disabled(index >= total - 1)
                .opacity(index >= total - 1 ? 0.3 : 1)
            }
            Button(category.isArchived ? "恢复" : "归档") {
                model.repo.setCategoryArchived(category, archived: !category.isArchived)
                model.bump()
                syncFields()
            }
            .buttonStyle(SecondaryButtonStyle(horizontalPadding: 9, verticalPadding: 5))

            IconActionButton(symbolName: "pencil", help: "编辑分类") {
                editingCategory = category
                showCategoryEditor = true
            }
            IconActionButton(symbolName: "trash", tint: Theme.danger, help: "删除分类") {
                deleteCategory(category)
            }
        }
        .padding(.vertical, 8)
        .opacity(category.isArchived ? 0.62 : 1)
    }

    // MARK: - 行为

    private func parseAmount(_ text: String) -> Decimal? {
        let cleaned = text
            .replacingOccurrences(of: "¥", with: "")
            .replacingOccurrences(of: "￥", with: "")
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX"))
    }

    private func syncFields() {
        let budget = BudgetService.canonicalBudget(for: editingMonthKey, in: budgets)
        if let budget, budget.totalLimit > 0 {
            totalLimitText = NSDecimalNumber(decimal: budget.totalLimit.rounded(2)).stringValue
        } else {
            totalLimitText = ""
        }
    }

    private func saveTotalLimit() {
        let value = parseAmount(totalLimitText) ?? 0
        guard value >= 0 else {
            totalFlash = "请输入有效金额"
            return
        }
        model.repo.setTotalLimit(value.rounded(2), monthKey: editingMonthKey)
        model.bump()
        totalFlash = value > 0 ? "已保存 \(DateHelpers.monthTitle(editingMonthKey)) 总预算 \(Formatters.currency(value))" : "已清除该月总预算"
    }

    private func deleteCategory(_ category: Category) {
        do {
            try model.repo.deleteCategory(category)
            model.bump()
            syncFields()
        } catch {
            categoryAlert = TransactionAlert(title: "无法删除分类", message: error.localizedDescription)
        }
    }
}
