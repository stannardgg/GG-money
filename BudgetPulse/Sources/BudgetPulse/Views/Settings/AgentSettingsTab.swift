import SwiftUI

/// AI 助手配置：模型服务商预设、Base URL / 模型 / API Key（Keychain）、连通性测试、离线规则兜底与工具说明。
struct AgentSettingsTab: View {
    @BPState private var preset: LLMPreset = .deepseek
    @BPState private var baseURL = ""
    @BPState private var modelName = ""
    @BPState private var apiKey = ""
    @BPState private var showKey = false
    @BPState private var offlineFallback = true
    @BPState private var loaded = false
    @BPState private var testing = false
    @BPState private var testMessage: String?
    @BPState private var testOK = false
    @BPState private var flash: String?

    private var currentConfig: LLMConfig {
        LLMConfig(preset: preset, baseURL: baseURL, model: modelName, apiKey: apiKey)
    }

    private var offlineBinding: Binding<Bool> {
        Binding(
            get: { offlineFallback },
            set: { newValue in
                offlineFallback = newValue
                LLMConfig.offlineFallbackEnabled = newValue
            }
        )
    }

    var body: some View {
        let config = currentConfig
        VStack(alignment: .leading, spacing: 16) {
            statusCard(config)
            configCard(config)
            offlineCard
            toolsCard
        }
        .onAppear { loadConfig() }
        .onChange(of: preset) { _, newValue in
            guard loaded else { return }
            testMessage = nil
            flash = nil
            if newValue != .custom {
                baseURL = newValue.defaultBaseURL
                modelName = newValue.defaultModel
            } else if LLMPreset.allCases.contains(where: { $0 != .custom && $0.defaultBaseURL == baseURL }) {
                baseURL = ""
                modelName = ""
            }
        }
    }

    private func loadConfig() {
        guard !loaded else { return }
        loaded = true
        let cfg = LLMConfig.load()
        preset = cfg.preset
        baseURL = cfg.baseURL
        modelName = cfg.model
        apiKey = cfg.apiKey
        offlineFallback = LLMConfig.offlineFallbackEnabled
    }

    // MARK: - 状态卡片

    private func statusCard(_ config: LLMConfig) -> some View {
        let ready = config.canRequestCloud
        let statusText: String
        let statusColor: Color
        if ready {
            statusText = "云端模型已就绪 · \(config.preset.displayName) / \(config.trimmedModel)"
            statusColor = Theme.brand
        } else if offlineFallback {
            statusText = "尚未配置云端模型，AI 助手当前使用离线规则引擎回答"
            statusColor = Theme.gold
        } else {
            statusText = "尚未配置云端模型，AI 助手暂不可用"
            statusColor = .secondary
        }

        return HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(statusColor.opacity(0.14)).frame(width: 36, height: 36)
                Image(systemName: ready ? "checkmark.seal.fill" : "sparkles")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(statusColor)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(statusText)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(ready ? .primary : statusColor)
                Text("支持 OpenAI / DeepSeek / Gemini（OpenAI 兼容端点）/ Ollama 本地模型及任意 OpenAI 兼容网关；采用 SSE 流式输出与多轮 Tool Calling。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 5) {
                    Image(systemName: "key.fill")
                        .font(.system(size: 9.5))
                    Text("API Key 状态：\(config.maskedKey) · 仅保存在本机私有文件（0600 权限），不上传")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 1)
            }
            Spacer(minLength: 0)
        }
        .cardStyle()
    }

    // MARK: - 模型配置卡片

    private func configCard(_ config: LLMConfig) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            CardTitle(title: "云端模型配置", subtitle: "工具调用（Function Calling）协议：OpenAI Chat Completions 兼容", symbolName: "slider.horizontal.3", tint: Theme.brand)

            fieldRow("服务商") {
                Picker("服务商", selection: $preset) {
                    ForEach(LLMPreset.allCases) { item in
                        Text(item.displayName).tag(item)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: 260, alignment: .leading)
                Spacer()
            }

            fieldRow("Base URL") {
                plainField("https://api.deepseek.com/v1", text: $baseURL)
            }

            fieldRow("模型名称") {
                plainField(preset == .deepseek ? "deepseek-chat" : (preset == .openai ? "gpt-4o-mini" : "模型 ID"), text: $modelName)
            }

            fieldRow("API Key") {
                HStack(spacing: 6) {
                    Group {
                        if showKey {
                            plainField("sk-...", text: $apiKey)
                        } else {
                            SecureField("sk-...（本地模型可留空）", text: $apiKey)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5, design: .monospaced))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.subtleFill))
                        }
                    }
                    IconActionButton(symbolName: showKey ? "eye.slash.fill" : "eye.fill", help: showKey ? "隐藏 API Key" : "显示 API Key") {
                        showKey.toggle()
                    }
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(preset.hint)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Divider().opacity(0.6)

            HStack(spacing: 10) {
                Button {
                    saveConfig()
                } label: {
                    Label("保存配置", systemImage: "square.and.arrow.down.fill")
                }
                .buttonStyle(PrimaryButtonStyle())

                Button {
                    testConnection()
                } label: {
                    HStack(spacing: 6) {
                        if testing {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                        }
                        Text(testing ? "正在测试连接…" : "测试连接")
                    }
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(testing || config.trimmedBaseURL.isEmpty || config.trimmedModel.isEmpty)

                if let flash {
                    Text(flash)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.brand)
                }
                Spacer(minLength: 0)
            }

            if let testMessage {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: testOK ? "checkmark.circle.fill" : "xmark.octagon.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(testOK ? Theme.brand : Theme.danger)
                    Text(testMessage)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(testOK ? Theme.brand : Theme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill((testOK ? Theme.brand : Theme.danger).opacity(0.08)))
            }
        }
        .cardStyle()
    }

    private func fieldRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .trailing)
            content()
        }
    }

    private func plainField(_ placeholder: String, text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(.system(size: 12.5, design: .monospaced))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.subtleFill))
    }

    // MARK: - 离线兜底

    private var offlineCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(title: "离线规则问答", subtitle: "未配置 API Key 时的本地兜底能力", symbolName: "bolt.horizontal.circle.fill", tint: Theme.gold)

            Toggle(isOn: offlineBinding) {
                Text("未配置云端模型时，使用离线规则引擎回答（预算状态 / 分类构成 / 最近账单 / 月度对比 / 待确认记账）")
                    .font(.system(size: 12.5, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            Text("离线规则引擎完全在本机运行，复用与云端模型相同的本地工具集与结构化卡片，不发送任何网络请求；配置好 API Key 后将自动切换为云端大模型。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle()
    }

    // MARK: - 工具说明

    private var toolsCard: some View {
        let rows: [(name: String, permission: String, desc: String)] = [
            ("get_budget_status", "只读", "查询月度总预算、已支出、剩余预算、已用比例与剩余天数"),
            ("query_expenses", "只读", "按日期范围 / 分类 / 关键词 / 金额区间筛选账单，支持排序与条数上限（默认 20，最大 50）"),
            ("get_category_breakdown", "只读", "各分类消费总额、笔数与占比"),
            ("compare_monthly_spending", "只读", "两个自然月总额对比、环比增减额与百分比、变化最大的前 3 个分类"),
            ("propose_record_expense", "需确认", "仅生成待确认记账草稿，不直接入库；用户在卡片上点击「确认记账」后才写入账本")
        ]
        return VStack(alignment: .leading, spacing: 11) {
            CardTitle(title: "账本工具集（Tool Calling）", subtitle: "只读查询自动执行 · 记账必须经用户确认", symbolName: "wrench.and.screwdriver.fill", tint: Color(hex: "#5E5CE6"))

            VStack(spacing: 7) {
                ForEach(rows, id: \.name) { row in
                    HStack(alignment: .top, spacing: 8) {
                        Text(row.name)
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .frame(width: 176, alignment: .leading)
                        PillTag(text: row.permission, color: row.permission == "只读" ? Theme.brand : Theme.gold)
                            .frame(width: 52, alignment: .leading)
                        Text(row.desc)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.subtleFill.opacity(0.55)))
                }
            }

            Text("隐私设计：聚合统计在本地 Swift 完成，仅向模型发送问题与工具返回的汇总 / 必要账单片段；System Prompt 注入当前本地日期与货币，禁止模型编造未经工具查询的数字。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle()
    }

    // MARK: - 行为

    private func saveConfig() {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBase.isEmpty, !trimmedModel.isEmpty else {
            flash = "请填写 Base URL 与模型名称"
            testOK = false
            return
        }
        baseURL = trimmedBase
        modelName = trimmedModel
        apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        currentConfig.save()
        flash = "已保存（API Key 已保存在本机私有配置）"
        testMessage = nil
    }

    private func testConnection() {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBase.isEmpty, !trimmedModel.isEmpty else {
            testOK = false
            testMessage = "请先填写 Base URL 与模型名称"
            return
        }
        baseURL = trimmedBase
        modelName = trimmedModel
        apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        currentConfig.save()
        flash = "已保存配置"

        let cfg = currentConfig
        testing = true
        testMessage = nil
        testOK = false
        Task {
            let provider = OpenAICompatibleProvider(config: cfg)
            do {
                let reply = try await provider.testConnection()
                testing = false
                testOK = true
                testMessage = "连接成功（\(cfg.preset.displayName) / \(cfg.trimmedModel)），模型回复：\(reply)"
            } catch {
                testing = false
                testOK = false
                testMessage = "连接失败：\(error.localizedDescription)"
            }
        }
    }
}
