import SwiftUI

/// 全局快捷键呼出的 Spotlight 风格快速记账悬浮窗：输入「咖啡 32」→ 实时解析 → 回车即记、ESC 关闭。
struct QuickCaptureView: View {
    @Environment(AppModel.self) private var model
    private var categories: [Category] { model.allCategoriesSorted }

    @AppStorage("bp.lastCategoryID") private var lastCategoryID: String = ""
    @BPState private var text: String = ""
    @BPState private var manualCategoryID: UUID?
    @BPState private var flashMessage: String?
    @BPState private var flashIsError = false
    @BPState private var flashWorkItem: DispatchWorkItem?
    @FocusState private var inputFocused: Bool

    private var activeCategories: [Category] { categories.filter { !$0.isArchived } }

    var body: some View {
        let now = model.now
        let active = activeCategories
        let parsed = QuickInputParser.parse(text, categories: active, now: now)
        let effectiveCategory = resolveCategory(parsed: parsed, active: active)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        ZStack {
            VisualEffectView(material: .hudWindow, blendingMode: .behindWindow, state: .active, cornerRadius: 22)
            Color.black.opacity(0.28)
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)

            VStack(alignment: .leading, spacing: 12) {
                inputRow(active: active)
                feedbackRow(parsed: parsed, effectiveCategory: effectiveCategory, trimmed: trimmed, now: now)
                categoryRow(active: active, parsed: parsed)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
        }
        .frame(width: 640, height: 192)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .preferredColorScheme(.dark)
        .onExitCommand { FloatingPanelController.shared.close() }
        .onReceive(NotificationCenter.default.publisher(for: .quickCaptureDidOpen)) { _ in
            resetForOpen()
        }
        .onAppear {
            resetForOpen()
        }
        .onChange(of: text) { _, _ in
            manualCategoryID = nil
        }
    }

    // MARK: - 输入行

    @ViewBuilder
    private func inputRow(active: [Category]) -> some View {
        HStack(spacing: 12) {
            Image(nsImage: BrandAssets.cornerIcon)
                .resizable()
                .frame(width: 34, height: 34)
                .shadow(color: .black.opacity(0.3), radius: 4, y: 2)

            TextField("记一笔… 例如：咖啡 32 加班 #可报销", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 20, weight: .medium, design: .rounded))
                .foregroundStyle(.white)
                .focused($inputFocused)
                .onSubmit { submit(parsed: QuickInputParser.parse(text, categories: active, now: model.now), active: active) }

            if !text.isEmpty {
                Button {
                    text = ""
                    inputFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.45))
                }
                .buttonStyle(.plain)
                .help("清空")
            }

            Text("esc")
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.55))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 1))
        }
    }

    // MARK: - 实时解析反馈行

    @ViewBuilder
    private func feedbackRow(parsed: ParsedQuickInput?, effectiveCategory: Category?, trimmed: String, now: Date) -> some View {
        HStack(spacing: 8) {
            if let flashMessage {
                Image(systemName: flashIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(flashIsError ? Color(hex: "#FFB020") : Theme.brandBright)
                Text(flashMessage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
            } else if trimmed.isEmpty {
                Image(systemName: "sparkles")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.5))
                Text("支持：咖啡 32 ｜ 打车 45.5 加班 ｜ 昨天 聚餐 268 #AA ｜ 自动识别分类、金额、备注、标签与日期")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            } else if let parsed, let category = effectiveCategory {
                HStack(spacing: 4) {
                    Image(systemName: category.symbolName)
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(category.name)
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(Color(hex: category.colorHex))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color(hex: category.colorHex).opacity(0.2)))

                Text(Formatters.currency(parsed.amount))
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .monospacedDigit()

                if !parsed.note.isEmpty {
                    chip(parsed.note, symbol: "text.alignleft")
                }
                ForEach(parsed.tags, id: \.self) { tag in
                    chip("#\(tag)", symbol: "tag.fill")
                }
                if !DateHelpers.calendar.isDate(parsed.occurredAt, inSameDayAs: now) {
                    chip(DateHelpers.friendlyDay(parsed.occurredAt, relativeTo: now), symbol: "calendar")
                }

                Spacer(minLength: 4)

                HStack(spacing: 4) {
                    Text("↵ 记入")
                    Text(category.name)
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Theme.brandBright)
                .lineLimit(1)
            } else {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Color(hex: "#FFB020"))
                Text("未识别到金额：请包含一个大于 0 的数字，例如「咖啡 32」")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color(hex: "#FFD27A"))
            }
            Spacer(minLength: 0)
        }
        .frame(height: 24)
        .clipped()
    }

    private func chip(_ text: String, symbol: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(.white.opacity(0.85))
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(Color.white.opacity(0.12)))
    }

    // MARK: - 分类快捷选择行

    @ViewBuilder
    private func categoryRow(active: [Category], parsed: ParsedQuickInput?) -> some View {
        HStack(spacing: 6) {
            Text("分类")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
                .padding(.trailing, 2)

            ForEach(active) { category in
                let isSelected = resolveCategory(parsed: parsed, active: active)?.id == category.id
                let color = Color(hex: category.colorHex)
                Button {
                    manualCategoryID = category.id
                    lastCategoryID = category.id.uuidString
                    inputFocused = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: category.symbolName)
                            .font(.system(size: 10, weight: .semibold))
                        Text(category.name)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    }
                    .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.65))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        Capsule().fill(isSelected ? color.opacity(0.55) : Color.white.opacity(0.08))
                    )
                    .overlay(
                        Capsule().strokeBorder(isSelected ? color.opacity(0.9) : Color.clear, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - 逻辑

    private func resolveCategory(parsed: ParsedQuickInput?, active: [Category]) -> Category? {
        if let parsed, let id = parsed.categoryID, let match = active.first(where: { $0.id == id }) {
            return match
        }
        if let manualCategoryID, let match = active.first(where: { $0.id == manualCategoryID }) {
            return match
        }
        if let saved = UUID(uuidString: lastCategoryID), let match = active.first(where: { $0.id == saved }) {
            return match
        }
        return active.first
    }

    private func resetForOpen() {
        flashWorkItem?.cancel()
        flashMessage = nil
        flashIsError = false
        text = ""
        manualCategoryID = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            inputFocused = true
        }
    }

    private func submit(parsed: ParsedQuickInput?, active: [Category]) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            FloatingPanelController.shared.close()
            return
        }
        guard let parsed, parsed.amount > 0, let category = resolveCategory(parsed: parsed, active: active) else {
            showFlash("未识别到有效金额，请检查输入（如：咖啡 32）", isError: true)
            return
        }
        guard model.repo.addExpense(
            amount: parsed.amount,
            category: category,
            occurredAt: parsed.occurredAt,
            note: parsed.note,
            tags: parsed.tags,
            countsTowardBudget: true
        ) != nil else {
            showFlash("金额必须大于 0", isError: true)
            return
        }
        model.bump()
        lastCategoryID = category.id.uuidString
        showFlash("已记入 \(category.name) \(Formatters.currency(parsed.amount))", isError: false)
        text = ""
        let work = DispatchWorkItem {
            FloatingPanelController.shared.close()
        }
        flashWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: work)
    }

    private func showFlash(_ message: String, isError: Bool) {
        flashMessage = message
        flashIsError = isError
    }
}
