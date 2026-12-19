import SwiftUI

/// 新增 / 编辑分类弹窗：名称、SF Symbol 图标、主题色。
struct CategoryEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    private var allCategories: [Category] { model.allCategoriesSorted }

    let category: Category?

    @BPState private var name = ""
    @BPState private var symbolName = "tag.fill"
    @BPState private var colorHex = "#12A67F"
    @BPState private var errorMessage: String?
    @BPState private var loaded = false

    private let symbols: [String] = [
        "fork.knife", "cup.and.saucer.fill", "car.fill", "bus.fill", "tram.fill", "airplane",
        "bag.fill", "cart.fill", "gamecontroller.fill", "film.fill", "music.note", "person.2.fill",
        "gift.fill", "laptopcomputer", "iphone", "creditcard.fill", "house.fill", "book.fill",
        "pawprint.fill", "heart.fill", "bolt.fill", "drop.fill", "star.fill", "tag.fill",
        "ticket.fill", "cross.case.fill", "dumbbell.fill", "paintbrush.fill", "banknote.fill", "ellipsis.circle.fill"
    ]

    private let colors: [String] = [
        "#FF9500", "#FF375F", "#FF6482", "#BF5AF2", "#5E5CE6", "#0A84FF",
        "#64D2FF", "#30B0C7", "#12A67F", "#30D158", "#A2845E", "#8E8E93"
    ]

    private var isEditing: Bool { category != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(nsImage: BrandAssets.cornerIcon)
                    .resizable()
                    .frame(width: 32, height: 32)
                Text(isEditing ? "编辑分类" : "新增分类")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                Spacer()
            }

            HStack(spacing: 10) {
                CategoryIconBadge(symbolName: symbolName, colorHex: colorHex, size: 44)
                TextField("分类名称，如 宠物开销", text: $name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .medium))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.subtleFill))
            }

            Text("选择图标")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 10), spacing: 7) {
                ForEach(symbols, id: \.self) { symbol in
                    Button {
                        symbolName = symbol
                    } label: {
                        Image(systemName: symbol)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(symbolName == symbol ? Color.white : Color.primary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 32)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(symbolName == symbol ? Color(hex: colorHex) : Theme.subtleFill)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help(symbol)
                }
            }

            Text("主题色")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 12), spacing: 8) {
                ForEach(colors, id: \.self) { hex in
                    Button {
                        colorHex = hex
                    } label: {
                        ZStack {
                            Circle().fill(Color(hex: hex)).frame(width: 26, height: 26)
                            if colorHex == hex {
                                Circle().strokeBorder(Color.primary.opacity(0.75), lineWidth: 2).frame(width: 31, height: 31)
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .frame(height: 32)
                    }
                    .buttonStyle(.plain)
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

            HStack {
                if isEditing, let category {
                    let count = (category.expenses ?? []).count
                    Text("该分类已有 \(count) 笔历史账单，修改名称与图标会同步到全部历史记录。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(isEditing ? "保存修改" : "新增分类") { save() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 470)
        .background(Theme.cardBackground)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let category {
                name = category.name
                symbolName = category.symbolName
                colorHex = category.colorHex
            }
        }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "请输入分类名称"
            return
        }
        let duplicate = allCategories.contains { other in
            other.id != category?.id && other.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
        }
        if duplicate {
            errorMessage = "已存在同名分类「\(trimmed)」，请换一个名称"
            return
        }
        if let category {
            model.repo.updateCategory(category, name: trimmed, symbolName: symbolName, colorHex: colorHex)
        } else {
            model.repo.addCategory(name: trimmed, symbolName: symbolName, colorHex: colorHex)
        }
        model.bump()
        dismiss()
    }
}
