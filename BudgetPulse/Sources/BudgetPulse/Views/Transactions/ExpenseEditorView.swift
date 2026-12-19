import SwiftUI

/// 新增 / 编辑账单弹窗（也可从菜单栏弹窗与概览页唤起）
struct ExpenseEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    private var categories: [Category] { model.allCategoriesSorted }

    let expense: Expense?

    @BPState private var amountText: String = ""
    @BPState private var noteText: String = ""
    @BPState private var tagsText: String = ""
    @BPState private var occurredAt: Date = Date()
    @BPState private var countsTowardBudget: Bool = true
    @BPState private var selectedCategoryID: UUID?
    @BPState private var errorMessage: String?
    @BPState private var loaded = false
    @FocusState private var amountFocused: Bool

    private var activeCategories: [Category] { categories.filter { !$0.isArchived } }
    private var isEditing: Bool { expense != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(nsImage: BrandAssets.cornerIcon)
                    .resizable()
                    .frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(isEditing ? "编辑账单" : "记一笔")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                    Text(isEditing ? "修改金额、分类、时间与备注" : "记录一笔本月额外开支，预算实时扣减")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            // 金额
            HStack(spacing: 6) {
                Text("¥")
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                TextField("0.00", text: $amountText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .focused($amountFocused)
                    .onSubmit { save() }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.subtleFill))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(amountFocused ? Theme.brand.opacity(0.6) : Color.clear, lineWidth: 1.5)
            )

            // 分类网格
            VStack(alignment: .leading, spacing: 8) {
                Text("分类")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(activeCategories) { category in
                        categoryButton(category)
                    }
                }
            }

            // 时间
            HStack {
                Label("发生时间", systemImage: "calendar")
                    .font(.system(size: 12.5, weight: .medium))
                Spacer()
                DatePicker("", selection: $occurredAt, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    .datePickerStyle(.compact)
                    .environment(\.locale, Locale(identifier: "zh_CN"))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.subtleFill))

            // 备注
            VStack(alignment: .leading, spacing: 6) {
                Text("备注")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                TextField("例如：加班打车、周末火锅", text: $noteText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.subtleFill))
                    .onSubmit { save() }
            }

            // 标签
            VStack(alignment: .leading, spacing: 6) {
                Text("标签（空格或逗号分隔）")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                TextField("例如：#冲动消费 #可报销", text: $tagsText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.subtleFill))
                    .onSubmit { save() }
            }

            // 是否计入预算
            HStack(alignment: .top, spacing: 10) {
                Toggle("", isOn: $countsTowardBudget)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text("计入本月额外预算")
                        .font(.system(size: 12.5, weight: .medium))
                    Text("关闭后账单仍保留在明细与统计中，但不会扣减剩余预算（适合报销、代付等）。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let errorMessage {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(errorMessage)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.danger)
            }

            Divider().opacity(0.6)

            HStack(spacing: 10) {
                Button("取消") { dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(isEditing ? "保存修改" : "记一笔") { save() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 460)
        .background(Theme.cardBackground)
        .onAppear { loadIfNeeded() }
    }

    private func categoryButton(_ category: Category) -> some View {
        let isSelected = selectedCategoryID == category.id
        let color = Color(hex: category.colorHex)
        return Button {
            selectedCategoryID = category.id
        } label: {
            VStack(spacing: 4) {
                Image(systemName: category.symbolName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(color)
                Text(category.name)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? color.opacity(0.15) : Theme.subtleFill.opacity(0.6))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isSelected ? color.opacity(0.75) : Theme.stroke, lineWidth: isSelected ? 1.5 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 载入与保存

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        if let expense {
            amountText = NSDecimalNumber(decimal: expense.amount).stringValue
            noteText = expense.note
            tagsText = expense.tags.map { "#\($0)" }.joined(separator: " ")
            occurredAt = min(expense.occurredAt, Date())
            countsTowardBudget = expense.countsTowardBudget
            selectedCategoryID = expense.category?.id
        } else {
            let saved = UserDefaults.standard.string(forKey: "bp.lastCategoryID") ?? ""
            if let savedID = UUID(uuidString: saved), activeCategories.contains(where: { $0.id == savedID }) {
                selectedCategoryID = savedID
            } else {
                selectedCategoryID = activeCategories.first?.id
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            amountFocused = true
        }
    }

    private func parseTags(_ raw: String) -> [String] {
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",，、;；"))
        let parts = raw.components(separatedBy: separators)
        var seen = Set<String>()
        var result: [String] = []
        for part in parts {
            let tag = part.trimmingCharacters(in: CharacterSet(charactersIn: "#＃")).trimmingCharacters(in: .whitespaces)
            if !tag.isEmpty, !seen.contains(tag) {
                seen.insert(tag)
                result.append(tag)
            }
        }
        return result
    }

    private func save() {
        let cleaned = amountText
            .replacingOccurrences(of: "¥", with: "")
            .replacingOccurrences(of: "￥", with: "")
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let amount = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")), amount > 0 else {
            errorMessage = "请输入大于 0 的有效金额"
            return
        }
        guard let category = activeCategories.first(where: { $0.id == selectedCategoryID }) ?? activeCategories.first else {
            errorMessage = "请先选择一个分类"
            return
        }
        let note = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
        let tags = parseTags(tagsText)

        if let expense {
            model.repo.updateExpense(
                expense,
                amount: amount,
                category: category,
                occurredAt: occurredAt,
                note: note,
                tags: tags,
                countsTowardBudget: countsTowardBudget
            )
        } else {
            model.repo.addExpense(
                amount: amount,
                category: category,
                occurredAt: occurredAt,
                note: note,
                tags: tags,
                countsTowardBudget: countsTowardBudget
            )
            UserDefaults.standard.set(category.id.uuidString, forKey: "bp.lastCategoryID")
        }
        model.bump()
        dismiss()
    }
}
