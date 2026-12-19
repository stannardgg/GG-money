import SwiftUI
import UniformTypeIdentifiers
import AppKit

enum TransactionRange: String, CaseIterable, Identifiable {
    case month = "本月"
    case threeMonths = "近3月"
    case year = "今年"
    case all = "全部"
    var id: String { rawValue }
}

struct TransactionAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    var confirmTitle: String? = nil
    var onConfirm: (() -> Void)? = nil
}

/// 账单明细：搜索、按分类 / 日期 / 金额区间筛选、行内快捷编辑与删除、CSV / JSON 导出。
struct TransactionsView: View {
    @Environment(AppModel.self) private var model
    private var expenses: [Expense] { model.allExpensesSorted }
    private var categories: [Category] { model.allCategoriesSorted }

    @BPState private var searchText = ""
    @BPState private var categoryFilter: UUID?
    @BPState private var range: TransactionRange = .month
    @BPState private var minAmountText = ""
    @BPState private var maxAmountText = ""
    @BPState private var onlyCounted = false
    @BPState private var editingExpense: Expense?
    @BPState private var showNewSheet = false
    @BPState private var activeAlert: TransactionAlert?

    var body: some View {
        let now = model.now
        let startDay = model.monthStartDay
        let currentKey = model.currentMonthKey
        let list = filteredExpenses(now: now, startDay: startDay)
        let total = list.reduce(Decimal.zero) { $0 + $1.amount }
        let countedTotal = list.filter(\.countsTowardBudget).reduce(Decimal.zero) { $0 + $1.amount }
        let grouped = Dictionary(grouping: list) { DateHelpers.startOfDay(for: $0.occurredAt) }
        let sortedDays = grouped.keys.sorted(by: >)
        let cycleHint = (range == .month && startDay != 1)
            ? "（\(DateHelpers.compactCycleRangeText(forMonthKey: currentKey, startDay: startDay))）"
            : ""

        VStack(spacing: 0) {
            PageHeader(
                title: "账单明细",
                subtitle: "筛选出 \(list.count) 笔\(cycleHint) · 合计 \(Formatters.currency(total))（计入预算 \(Formatters.currency(countedTotal))）"
            ) {
                HStack(spacing: 8) {
                    Button {
                        exportCSV(list)
                    } label: {
                        Label("导出 CSV", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .help("将当前筛选结果导出为 CSV（UTF-8 带 BOM，Excel 可直接打开）")

                    Button {
                        exportJSONBackup()
                    } label: {
                        Label("备份 JSON", systemImage: "externaldrive.badge.checkmark")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .help("导出完整账单与预算的 JSON 备份，可在「设置 → 数据与扩展」恢复")

                    Button {
                        showNewSheet = true
                    } label: {
                        Label("记一笔", systemImage: "plus")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 14)

            filterBar
                .padding(.horizontal, 28)
                .padding(.bottom, 14)

            if list.isEmpty {
                emptyState(now: now)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0, pinnedViews: []) {
                        ForEach(sortedDays, id: \.self) { day in
                            daySection(day: day, items: grouped[day] ?? [])
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.bottom, 32)
                }
            }
        }
        .background(Theme.pageBackground)
        .sheet(isPresented: $showNewSheet) {
            ExpenseEditorView(expense: nil)
        }
        .sheet(item: $editingExpense) { expense in
            ExpenseEditorView(expense: expense)
        }
        .alert(item: $activeAlert) { info in
            if let confirmTitle = info.confirmTitle {
                return Alert(
                    title: Text(info.title),
                    message: Text(info.message),
                    primaryButton: .destructive(Text(confirmTitle)) { info.onConfirm?() },
                    secondaryButton: .cancel(Text("取消"))
                )
            }
            return Alert(title: Text(info.title), message: Text(info.message), dismissButton: .default(Text("好")))
        }
    }

    // MARK: - 筛选栏

    private var filterBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("搜索备注 / 分类 / 标签", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(minWidth: 150, maxWidth: 210)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.subtleFill))

            Picker("分类", selection: $categoryFilter) {
                Text("全部分类").tag(UUID?.none)
                ForEach(categories) { category in
                    Text(category.isArchived ? "\(category.name)（已归档）" : category.name).tag(Optional(category.id))
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: 116)

            Picker("时间", selection: $range) {
                ForEach(TransactionRange.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 220)

            HStack(spacing: 4) {
                Text("¥").font(.system(size: 11.5)).foregroundStyle(.secondary)
                TextField("最低", text: $minAmountText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .frame(width: 42)
                Text("–").font(.system(size: 11)).foregroundStyle(.secondary)
                TextField("最高", text: $maxAmountText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .frame(width: 42)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.subtleFill))

            Toggle("仅计入预算", isOn: $onlyCounted)
                .toggleStyle(.checkbox)
                .font(.system(size: 12))
                .fixedSize()

            Spacer(minLength: 0)

            if hasActiveFilters {
                Button("清除筛选") { clearFilters() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.brand)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .cardStyle(padding: 0, cornerRadius: 14)
    }

    private var hasActiveFilters: Bool {
        !searchText.isEmpty || categoryFilter != nil || range != .month || !minAmountText.isEmpty || !maxAmountText.isEmpty || onlyCounted
    }

    private func clearFilters() {
        searchText = ""
        categoryFilter = nil
        range = .month
        minAmountText = ""
        maxAmountText = ""
        onlyCounted = false
    }

    // MARK: - 列表

    private func daySection(day: Date, items: [Expense]) -> some View {
        let dayTotal = items.reduce(Decimal.zero) { $0 + $1.amount }
        return VStack(spacing: 0) {
            HStack {
                Text(DateHelpers.friendlyDay(day, relativeTo: model.now))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(items.count) 笔 · \(Formatters.currency(dayTotal))")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .padding(.top, 14)
            .padding(.bottom, 7)

            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, expense in
                    TransactionRow(
                        expense: expense,
                        onEdit: { editingExpense = expense },
                        onDelete: { confirmDelete(expense) }
                    )
                    if index < items.count - 1 {
                        Divider().opacity(0.55).padding(.leading, 58)
                    }
                }
            }
            .cardStyle(padding: 0, cornerRadius: 14)
        }
    }

    @ViewBuilder
    private func emptyState(now: Date) -> some View {
        VStack(spacing: 12) {
            EmptyStateView(
                symbolName: hasActiveFilters ? "line.3.horizontal.decrease.circle" : "tray",
                title: hasActiveFilters ? "没有符合筛选条件的账单" : "\(DateHelpers.monthTitle(DateHelpers.monthKey(for: now)))还没有账单",
                message: hasActiveFilters ? "试试调整关键词、时间范围或金额区间。" : "点击「记一笔」开始记录，或按 ⌘⇧E 随时呼出悬浮记账窗。"
            )
            if hasActiveFilters {
                Button("清除全部筛选") { clearFilters() }
                    .buttonStyle(SecondaryButtonStyle())
            } else {
                Button("记一笔") { showNewSheet = true }
                    .buttonStyle(PrimaryButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 60)
    }

    // MARK: - 数据筛选

    private func parseAmount(_ text: String) -> Decimal? {
        let cleaned = text.replacingOccurrences(of: "¥", with: "").replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty, let value = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")), value >= 0 else { return nil }
        return value
    }

    private func filteredExpenses(now: Date, startDay: Int) -> [Expense] {
        let cal = DateHelpers.calendar
        let currentKey = DateHelpers.monthKey(for: now, startDay: startDay)
        let minAmount = parseAmount(minAmountText)
        let maxAmount = parseAmount(maxAmountText)
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let threeMonthStart = DateHelpers.monthInterval(forMonthKey: DateHelpers.shiftMonthKey(currentKey, by: -2), startDay: startDay).start
        let yearComps = DateComponents(year: cal.component(.year, from: now), month: 1, day: 1)
        let yearStart = cal.date(from: yearComps) ?? now

        return expenses.filter { expense in
            if let categoryFilter, expense.category?.id != categoryFilter { return false }
            switch range {
            case .month:
                if DateHelpers.monthKey(for: expense.occurredAt, startDay: startDay) != currentKey { return false }
            case .threeMonths:
                if expense.occurredAt < threeMonthStart { return false }
            case .year:
                if expense.occurredAt < yearStart { return false }
            case .all:
                break
            }
            if onlyCounted && !expense.countsTowardBudget { return false }
            if let minAmount, expense.amount < minAmount { return false }
            if let maxAmount, expense.amount > maxAmount { return false }
            if !query.isEmpty {
                let haystack = "\(expense.note) \(expense.categoryName) \(expense.tags.joined(separator: " "))".lowercased()
                if !haystack.contains(query) { return false }
            }
            return true
        }
    }

    // MARK: - 行为

    private func confirmDelete(_ expense: Expense) {
        activeAlert = TransactionAlert(
            title: "删除这笔账单？",
            message: "\(expense.categoryName) \(Formatters.currency(expense.amount))\(expense.note.isEmpty ? "" : "（\(expense.note)）")。删除后无法恢复，预算会实时回补。",
            confirmTitle: "删除",
            onConfirm: {
                model.repo.deleteExpense(expense)
                model.bump()
            }
        )
    }

    private func exportCSV(_ list: [Expense]) {
        guard !list.isEmpty else {
            activeAlert = TransactionAlert(title: "没有可导出的账单", message: "当前筛选条件下没有账单。请调整筛选条件后再试。")
            return
        }
        let panel = NSSavePanel()
        panel.title = "导出账单 CSV"
        panel.prompt = "导出"
        panel.nameFieldStringValue = "BudgetPulse-账单-\(DateHelpers.dayString(Date())).csv"
        panel.allowedContentTypes = [UTType.commaSeparatedText]
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try ExportService.writeCSV(expenses: list, to: url)
                activeAlert = TransactionAlert(title: "导出成功", message: "已导出 \(list.count) 笔账单（CSV，UTF-8 带 BOM）到：\n\(url.path)")
            } catch {
                activeAlert = TransactionAlert(title: "导出失败", message: error.localizedDescription)
            }
        }
    }

    private func exportJSONBackup() {
        let all = model.repo.allExpenses()
        let budgets = model.repo.allBudgets()
        let panel = NSSavePanel()
        panel.title = "导出完整备份 JSON"
        panel.prompt = "导出"
        panel.nameFieldStringValue = "BudgetPulse-备份-\(DateHelpers.dayString(Date())).json"
        panel.allowedContentTypes = [UTType.json]
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let data = try ExportService.jsonData(expenses: all, budgets: budgets)
                try data.write(to: url, options: .atomic)
                activeAlert = TransactionAlert(title: "备份成功", message: "已导出 \(all.count) 笔账单与 \(budgets.count) 个月度预算到：\n\(url.path)\n\n可在「设置 → 数据与扩展」中恢复。")
            } catch {
                activeAlert = TransactionAlert(title: "备份失败", message: error.localizedDescription)
            }
        }
    }
}

// MARK: - 账单行

struct TransactionRow: View {
    let expense: Expense
    let onEdit: () -> Void
    let onDelete: () -> Void
    @BPState private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            CategoryIconBadge(symbolName: expense.symbolName, colorHex: expense.colorHex, size: 38)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(expense.note.isEmpty ? expense.categoryName : expense.note)
                        .font(.system(size: 13.5, weight: .medium))
                        .lineLimit(1)
                    if !expense.countsTowardBudget {
                        PillTag(text: "不计入预算", color: .secondary)
                    }
                    ForEach(expense.tags.prefix(3), id: \.self) { tag in
                        PillTag(text: "#\(tag)", color: Color(hex: expense.colorHex))
                    }
                }
                HStack(spacing: 5) {
                    Text(expense.categoryName)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color(hex: expense.colorHex))
                    Text("· \(DateHelpers.timeString(expense.occurredAt))")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                IconActionButton(symbolName: "pencil", help: "编辑", action: onEdit)
                    .opacity(hovering ? 1 : 0.0)
                IconActionButton(symbolName: "trash", tint: Theme.danger, help: "删除", action: onDelete)
                    .opacity(hovering ? 1 : 0.0)
            }
            .animation(.easeInOut(duration: 0.12), value: hovering)

            Text("-\(Formatters.currency(expense.amount))")
                .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(expense.countsTowardBudget ? .primary : .secondary)
                .frame(minWidth: 92, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(hovering ? Theme.subtleFill.opacity(0.55) : Color.clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            Button("编辑") { onEdit() }
            Button("删除", role: .destructive) { onDelete() }
        }
    }
}
