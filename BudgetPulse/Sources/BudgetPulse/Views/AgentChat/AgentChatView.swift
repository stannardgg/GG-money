import SwiftUI

/// AI 财务助手对话页：快捷提问 Chips、流式回答、工具调用轨迹与内联结构化卡片。
struct AgentChatView: View {
    @Environment(AppModel.self) private var model
    @BPState private var inputText: String = ""
    @FocusState private var inputFocused: Bool

    private var agent: AgentOrchestrator { model.agent }

    var body: some View {
        let config = LLMConfig.load()
        VStack(spacing: 0) {
            header(config)
                .padding(.horizontal, 28)
                .padding(.top, 24)
                .padding(.bottom, 14)
            Divider().opacity(0.5)
            if agent.messages.isEmpty {
                emptyState(config: config)
            } else {
                messageList
            }
            Divider().opacity(0.5)
            inputBar
        }
        .background(Theme.pageBackground)
    }

    // MARK: - 页头

    private func header(_ config: LLMConfig) -> some View {
        PageHeader(
            title: "AI 财务助手",
            subtitle: "自然语言查账 · 所有金额均由本地账本工具精确计算，不编造数字"
        ) {
            HStack(spacing: 8) {
                engineBadge(config)
                Button("清空对话") {
                    agent.clearConversation()
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(agent.messages.isEmpty || agent.isStreaming)
            }
        }
    }

    @ViewBuilder
    private func engineBadge(_ config: LLMConfig) -> some View {
        if config.canRequestCloud {
            badgeView(text: "云端已配置 · \(config.preset.displayName) / \(config.trimmedModel)", color: Theme.brand, symbol: "checkmark.seal.fill")
        } else if LLMConfig.offlineFallbackEnabled {
            badgeView(text: "离线规则引擎", color: Theme.gold, symbol: "bolt.horizontal.circle.fill")
        } else {
            Button {
                model.selectedSection = .settings
            } label: {
                badgeView(text: "未配置模型 · 去设置", color: .secondary, symbol: "exclamationmark.circle.fill")
            }
            .buttonStyle(.plain)
        }
    }

    private func badgeView(text: String, color: Color, symbol: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
            Text(text).font(.system(size: 11, weight: .semibold)).lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Capsule().fill(color.opacity(0.12)))
    }

    // MARK: - 空状态

    private func emptyState(config: LLMConfig) -> some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(nsImage: BrandAssets.largeIcon)
                    .resizable()
                    .frame(width: 84, height: 84)
                    .shadow(color: Theme.brand.opacity(0.25), radius: 12, y: 6)

                VStack(spacing: 6) {
                    Text("问问你的账本")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                    Text("支持查询剩余预算、分类构成、指定条件账单与月度对比；\n回答下方会自动附带预算进度、账单列表等结构化卡片。")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                }

                if !config.canRequestCloud && LLMConfig.offlineFallbackEnabled {
                    HStack(spacing: 7) {
                        Image(systemName: "bolt.horizontal.circle.fill")
                            .foregroundStyle(Theme.gold)
                        Text("尚未配置云端模型 API Key，当前由离线规则引擎回答。可在「预算与设置 → AI 助手」配置 DeepSeek / OpenAI / Gemini / Ollama 等 OpenAI 兼容接口。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(11)
                    .frame(maxWidth: 640, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.gold.opacity(0.09)))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.gold.opacity(0.25), lineWidth: 1))
                }

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(AgentQuickPrompts.all, id: \.self) { prompt in
                        Button {
                            send(prompt)
                        } label: {
                            HStack(spacing: 9) {
                                Image(systemName: "sparkle")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Theme.brand)
                                Text(prompt)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .multilineTextAlignment(.leading)
                                    .lineLimit(2)
                                Spacer(minLength: 4)
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 13)
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Theme.cardBackground))
                            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
                            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: 700)

                HStack(spacing: 6) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.brand)
                    Text("账本保存在本机 · 仅将问题与工具聚合结果发送给模型 · API Key 保存在本机私有配置")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .padding(.top, 2)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 30)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - 消息列表

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(agent.messages) { message in
                        ChatMessageRow(message: message)
                            .id(message.id)
                    }
                    Color.clear.frame(height: 1).id("bp-bottom")
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 20)
                .frame(maxWidth: 880, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: agent.messages.count) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo("bp-bottom", anchor: .bottom)
                }
            }
            .onChange(of: agent.messages.last?.text) { _, _ in
                if agent.isStreaming {
                    proxy.scrollTo("bp-bottom", anchor: .bottom)
                }
            }
            .onChange(of: agent.messages.last?.cards.count) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo("bp-bottom", anchor: .bottom)
                }
            }
        }
    }

    // MARK: - 输入栏

    private var inputBar: some View {
        let canSend = !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !agent.isStreaming
        return VStack(spacing: 7) {
            HStack(alignment: .center, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    TextField("问问你的账本，例如：这个月还剩多少预算？", text: $inputText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5))
                        .focused($inputFocused)
                        .onSubmit { send(inputText) }
                        .disabled(agent.isStreaming)
                    if !inputText.isEmpty && !agent.isStreaming {
                        Button {
                            inputText = ""
                            inputFocused = true
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.subtleFill))

                if agent.isStreaming {
                    Button {
                        agent.stop()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 11, weight: .bold))
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(PrimaryButtonStyle(color: Theme.danger, horizontalPadding: 12, verticalPadding: 9))
                    .help("停止生成")
                } else {
                    Button {
                        send(inputText)
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 12.5, weight: .bold))
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(PrimaryButtonStyle(color: canSend ? Theme.brand : Color.gray.opacity(0.45), horizontalPadding: 12, verticalPadding: 9))
                    .disabled(!canSend)
                    .help("发送（↵）")
                }
            }

            HStack(spacing: 12) {
                Text("↵ 发送 · 对话仅保存在本机内存中")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                Spacer()
                if !AgentQuickPrompts.all.isEmpty {
                    Menu {
                        ForEach(AgentQuickPrompts.all, id: \.self) { prompt in
                            Button(prompt) { send(prompt) }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "sparkles")
                            Text("快捷提问")
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.brand)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(agent.isStreaming)
                }
            }
            .padding(.horizontal, 2)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 13)
    }

    private func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !agent.isStreaming else { return }
        inputText = ""
        agent.send(trimmed)
    }
}

// MARK: - 单条消息

struct ChatMessageRow: View {
    let message: ChatMessage

    var body: some View {
        if message.role == .user {
            HStack(spacing: 0) {
                Spacer(minLength: 70)
                Text(message.text)
                    .font(.system(size: 13.5))
                    .foregroundStyle(.white)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Theme.brandGradient)
                    )
            }
        } else {
            HStack(alignment: .top, spacing: 10) {
                Image(nsImage: BrandAssets.smallIcon)
                    .resizable()
                    .frame(width: 28, height: 28)
                    .shadow(color: .black.opacity(0.12), radius: 3, y: 1)

                VStack(alignment: .leading, spacing: 9) {
                    if let tag = message.engineTag {
                        PillTag(text: tag, color: tag.contains("离线") ? Theme.gold : Theme.brand)
                    }
                    if !message.activities.isEmpty {
                        activitiesView
                    }
                    if !message.text.isEmpty {
                        markdownText(message.text)
                    }
                    if message.isStreaming && message.text.isEmpty {
                        typingIndicator
                    }
                    ForEach(message.cards) { card in
                        AgentCardView(card: card)
                    }
                }
                .frame(maxWidth: 620, alignment: .leading)

                Spacer(minLength: 0)
            }
        }
    }

    private var activitiesView: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(message.activities) { activity in
                HStack(spacing: 6) {
                    Image(systemName: activity.isError ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(activity.isError ? Theme.danger : Theme.brand)
                    Text(activity.title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(activity.summary)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.subtleFill.opacity(0.85)))
            }
        }
    }

    private var typingIndicator: some View {
        HStack(spacing: 7) {
            ProgressView()
                .controlSize(.small)
            Text("正在思考并调用本地账本工具…")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func markdownText(_ text: String) -> some View {
        if let attributed = try? AttributedString(
            markdown: text,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            Text(attributed)
                .font(.system(size: 13.5))
                .lineSpacing(4)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text(text)
                .font(.system(size: 13.5))
                .lineSpacing(4)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
