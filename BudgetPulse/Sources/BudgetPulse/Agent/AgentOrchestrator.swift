import Foundation
import Observation

/// AI 对话编排器：管理消息列表、流式输出、多轮 Tool Calling 循环与待确认记账草稿。
@MainActor
@Observable
final class AgentOrchestrator {
    private let repo: LedgerRepository
    let tools: LedgerToolRegistry

    var messages: [ChatMessage] = []
    var isStreaming: Bool = false
    var lastError: String?

    private var streamTask: Task<Void, Never>?
    private let maxToolRounds = 5

    init(repo: LedgerRepository) {
        self.repo = repo
        self.tools = LedgerToolRegistry(repo: repo)
    }

    // MARK: - 对外接口

    func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isStreaming else { return }
        streamTask?.cancel()
        streamTask = Task { [weak self] in
            await self?.performSend(trimmed)
        }
    }

    func stop() {
        streamTask?.cancel()
        streamTask = nil
        for index in messages.indices where messages[index].isStreaming {
            messages[index].isStreaming = false
        }
        isStreaming = false
    }

    func clearConversation() {
        stop()
        messages.removeAll()
        lastError = nil
    }

    /// 用户在界面点击「确认记账」后写入账本
    func confirmProposal(cardID: UUID) {
        guard let messageIndex = messages.firstIndex(where: { $0.cards.contains(where: { $0.id == cardID }) }),
              let cardIndex = messages[messageIndex].cards.firstIndex(where: { $0.id == cardID }),
              case .proposal(var draft) = messages[messageIndex].cards[cardIndex].kind,
              !draft.isConfirmed else { return }

        let all = repo.allCategories()
        guard let category = all.first(where: { $0.name == draft.categoryName && !$0.isArchived }) ?? all.first(where: { $0.name == draft.categoryName }) else {
            draft.errorMessage = "未找到分类「\(draft.categoryName)」，无法记账"
            messages[messageIndex].cards[cardIndex].kind = .proposal(draft)
            return
        }
        guard let expense = repo.addExpense(
            amount: draft.amount,
            category: category,
            occurredAt: draft.occurredAt,
            note: draft.note,
            tags: []
        ) else {
            draft.errorMessage = "金额无效，无法记账"
            messages[messageIndex].cards[cardIndex].kind = .proposal(draft)
            return
        }
        _ = expense
        draft.isConfirmed = true
        draft.errorMessage = nil
        messages[messageIndex].cards[cardIndex].kind = .proposal(draft)
        let notePart = draft.note.isEmpty ? "" : "（\(draft.note)）"
        messages.append(
            ChatMessage(
                role: .assistant,
                text: "已记录：\(draft.categoryName) \(Formatters.currency(draft.amount))\(notePart)，发生日期 \(DateHelpers.dayString(draft.occurredAt))。本月预算已实时更新。",
                engineTag: "本地记账"
            )
        )
    }

    func dismissProposal(cardID: UUID) {
        guard let messageIndex = messages.firstIndex(where: { $0.cards.contains(where: { $0.id == cardID }) }) else { return }
        messages[messageIndex].cards.removeAll { $0.id == cardID }
    }

    // MARK: - 主流程

    private func performSend(_ text: String) async {
        lastError = nil
        messages.append(ChatMessage(role: .user, text: text))
        let assistantID = UUID()
        messages.append(ChatMessage(id: assistantID, role: .assistant, text: "", isStreaming: true))
        isStreaming = true
        defer {
            isStreaming = false
            if let index = messages.firstIndex(where: { $0.id == assistantID }), messages[index].isStreaming {
                messages[index].isStreaming = false
            }
        }

        let config = LLMConfig.load()
        if !config.canRequestCloud {
            if LLMConfig.offlineFallbackEnabled {
                runOfflineEngine(text, assistantID: assistantID)
                return
            }
            let hint: String
            if config.missingKey {
                hint = "尚未配置云端模型的 API Key。请前往「预算与设置 → AI 助手」填写 Base URL、模型名称与 API Key（支持 DeepSeek / OpenAI / Gemini / Ollama 等 OpenAI 兼容接口）。\n\n也可以在设置中开启「离线规则问答」，无需 API Key 即可体验 AI 助手的工具查询与卡片。"
            } else {
                hint = "尚未完成模型接口配置（Base URL 与模型名称不能为空）。请前往「预算与设置 → AI 助手」进行配置。"
            }
            updateAssistant(assistantID) { $0.text = hint }
            return
        }

        await runCloudLoop(text, assistantID: assistantID, config: config)
    }

    private func runCloudLoop(_ userText: String, assistantID: UUID, config: LLMConfig) async {
        let provider = OpenAICompatibleProvider(config: config)
        var working: [LLMMessage] = [LLMMessage(role: .system, content: systemPrompt())]
        // 历史上下文：只保留已完成的 user / assistant 文本（不含当前流式占位）
        for message in messages.dropLast() where message.id != assistantID {
            if message.role == .user, !message.text.isEmpty {
                working.append(LLMMessage(role: .user, content: message.text))
            } else if message.role == .assistant, !message.text.isEmpty {
                working.append(LLMMessage(role: .assistant, content: message.text))
            }
        }
        let definitions = tools.definitions()
        var lastSummary = ""
        var gotAnyError = false

        for round in 0..<maxToolRounds {
            if Task.isCancelled { return }
            let stream: AsyncThrowingStream<LLMStreamEvent, Error>
            do {
                stream = try await provider.streamChat(messages: working, tools: definitions)
            } catch {
                if Task.isCancelled { return }
                appendError(error.localizedDescription, assistantID: assistantID)
                gotAnyError = true
                break
            }

            var roundText = ""
            var toolCalls: [LLMToolCall] = []
            do {
                for try await event in stream {
                    if Task.isCancelled { return }
                    switch event {
                    case .textDelta(let delta):
                        roundText += delta
                        appendText(delta, assistantID: assistantID, newRound: round > 0 && messages.first(where: { $0.id == assistantID })?.text.isEmpty == true)
                    case .toolCalls(let calls):
                        toolCalls = calls
                    case .completed:
                        break
                    }
                }
            } catch {
                if Task.isCancelled { return }
                appendError(error.localizedDescription, assistantID: assistantID)
                gotAnyError = true
                break
            }

            if toolCalls.isEmpty {
                break
            }

            // 将助手带 tool_calls 的消息加入工作上下文
            working.append(LLMMessage(role: .assistant, content: roundText, toolCalls: toolCalls))
            for call in toolCalls {
                if Task.isCancelled { return }
                let result = tools.execute(name: call.name, argumentsJSON: call.argumentsJSON)
                appendActivity(
                    ToolActivityRecord(toolName: result.toolName, title: result.title, summary: result.summary, isError: result.isError),
                    assistantID: assistantID
                )
                if let card = result.card {
                    appendCard(card, assistantID: assistantID)
                }
                if !result.isError { lastSummary = result.summary }
                working.append(LLMMessage(role: .tool, content: result.json, toolCallID: call.id, name: call.name))
            }
        }

        // 兜底：模型只返回了工具调用而没有文字总结
        if let message = messages.first(where: { $0.id == assistantID }),
           !gotAnyError,
           message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let fallback = lastSummary.isEmpty ? "已完成查询，结果见下方卡片。" : lastSummary
            updateAssistant(assistantID) { $0.text = fallback }
        }
    }

    // MARK: - 消息更新辅助

    private func updateAssistant(_ id: UUID, _ mutate: (inout ChatMessage) -> Void) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        mutate(&messages[index])
    }

    private func appendText(_ delta: String, assistantID: UUID, newRound: Bool) {
        updateAssistant(assistantID) { message in
            if message.text.isEmpty {
                message.text = delta
            } else if newRound {
                message.text += "\n\n" + delta
            } else {
                message.text += delta
            }
        }
    }

    private func appendActivity(_ record: ToolActivityRecord, assistantID: UUID) {
        updateAssistant(assistantID) { $0.activities.append(record) }
    }

    private func appendCard(_ card: AgentCard, assistantID: UUID) {
        updateAssistant(assistantID) { message in
            let trimmed = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && !message.text.hasSuffix("\n\n") {
                message.text += "\n\n"
            }
            message.cards.append(card)
        }
    }

    private func appendError(_ description: String, assistantID: UUID) {
        lastError = description
        updateAssistant(assistantID) { message in
            message.errorText = description
            let prefix = message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "\n\n"
            message.text += "\(prefix)⚠️ 模型请求失败：\(description)\n请检查「预算与设置 → AI 助手」中的接口地址、模型名称与 API Key；也可在设置中开启「离线规则问答」继续使用。"
        }
    }

    // MARK: - System Prompt

    private func systemPrompt() -> String {
        let now = Date()
        let cal = DateHelpers.calendar
        let comps = cal.dateComponents([.weekday], from: now)
        let weekdayNames = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let weekday = weekdayNames[max(0, min(6, (comps.weekday ?? 1) - 1))]
        let dayText = DateHelpers.dayString(now)
        let monthKey = DateHelpers.monthKey(for: now)
        let previousKey = DateHelpers.shiftMonthKey(monthKey, by: -1)
        let startDay = DateHelpers.monthStartDay
        let cycleRange = DateHelpers.cycleRangeText(forMonthKey: monthKey, startDay: startDay)
        let categoryNames = repo.activeCategories().map(\.name).joined(separator: "、")

        return """
        你是 BudgetPulse（macOS 本地优先的记账与预算软件）内置的财务助手，帮助用户理解「本月额外开支」与「剩余预算」。

        【当前环境】
        - 本地日期：\(dayText)（\(weekday)）；当前预算周期：\(monthKey)（每月\(startDay)日起，\(cycleRange)）；上周期：\(previousKey)
        - 默认货币：人民币（CNY，符号 ¥）
        - 现有分类：\(categoryNames)

        【工具使用规则】
        1. 任何涉及金额、账单明细、预算、占比、月度对比的问题，必须先调用工具获取本地精确数据；严禁凭空编造或猜测任何数字。
        2. 涉及“还剩/预算/预算进度”调用 get_budget_status；涉及“哪类花最多/分类占比/构成”调用 get_category_breakdown；涉及“对比上月/环比”调用 compare_monthly_spending；涉及“最近/最贵/某分类或关键词的账单”调用 query_expenses。
        3. 工具返回的 JSON 是本地账本的精确结果，金额四舍五入保留两位小数并带 ¥ 符号；若工具返回 error 字段，请根据提示修正参数或如实告知用户。
        4. 用户明确要求记账时，调用 propose_record_expense 生成待确认草稿；绝不能说“已经记好了”，必须提示用户在卡片上点击「确认记账」。
        5. 工具参数中的分类名称必须使用现有分类；日期使用 YYYY-MM-DD，月份使用 YYYY-MM。
        6. 与记账、预算、消费无关的问题，简短回应并引导回账本话题。

        【回答风格】
        - 使用简体中文，先给结论再给关键数据，简洁清晰，可使用短列表。
        - 不要重复罗列全部工具原始 JSON；界面会自动在回答下方渲染预算进度、账单列表、分类占比等结构化卡片，你只需提炼重点与建议。
        """
    }

    // MARK: - 离线规则引擎（未配置 API Key 时的本地兜底）

    private func runOfflineEngine(_ text: String, assistantID: UUID) {
        let now = Date()
        let currentKey = DateHelpers.monthKey(for: now)
        let previousKey = DateHelpers.shiftMonthKey(currentKey, by: -1)
        let budgets = repo.canonicalBudgets()
        let expenses = repo.allExpenses()
        let categories = repo.allCategories()
        let active = categories.filter { !$0.isArchived }

        updateAssistant(assistantID) { $0.engineTag = "离线规则引擎 · 未调用云端模型" }

        func runTool(_ name: String, _ args: [String: Any]) -> ToolExecutionResult {
            let result = tools.execute(name: name, argumentsJSON: LedgerToolRegistry.encodeJSON(args))
            appendActivity(
                ToolActivityRecord(toolName: result.toolName, title: result.title, summary: result.summary, isError: result.isError),
                assistantID: assistantID
            )
            if let card = result.card { appendCard(card, assistantID: assistantID) }
            return result
        }

        // 1) 记账意图
        let recordKeywords = ["记一笔", "帮我记", "记个账", "记账", "记录一笔", "记下"]
        if let keyword = recordKeywords.first(where: { text.contains($0) }) {
            var cleaned = text.replacingOccurrences(of: keyword, with: " ")
            cleaned = cleaned.replacingOccurrences(of: "：", with: " ").replacingOccurrences(of: ":", with: " ")
            if let parsed = QuickInputParser.parse(cleaned, categories: active, now: now) {
                let categoryName = parsed.categoryName ?? active.first(where: { $0.name == "其他额外" })?.name ?? active.first?.name ?? ""
                var args: [String: Any] = [
                    "amount": NSNumber(value: parsed.amount.doubleValue),
                    "category_name": categoryName,
                    "occurred_at": DateHelpers.dayString(parsed.occurredAt)
                ]
                if !parsed.note.isEmpty { args["note"] = parsed.note }
                let result = runTool("propose_record_expense", args)
                let reply = result.isError
                    ? "我没能生成记账草稿：\(result.summary)。可以换一种说法，例如「记一笔：咖啡 32」。"
                    : "我为你生成了一份待确认的记账草稿（\(categoryName) \(Formatters.currency(parsed.amount))）。核对无误后，点击下方卡片的「确认记账」才会真正写入账本。"
                updateAssistant(assistantID) { $0.text = reply }
                return
            }
            updateAssistant(assistantID) { $0.text = "请按「记一笔：咖啡 32」或「记一笔 打车 45.5 加班」的格式告诉我金额与用途，我会生成待确认草稿。" }
            return
        }

        // 2) 月度对比意图
        let compareIntent = text.contains("对比") || text.contains("环比") || text.contains("比较")
            || ((text.contains("上个月") || text.contains("上月")) && (text.contains("涨") || text.contains("多") || text.contains("少") || text.contains("比")))
        if compareIntent {
            let result = runTool("compare_monthly_spending", ["month_a": previousKey, "month_b": currentKey])
            let comparison = AnalyticsService.compare(monthA: previousKey, monthB: currentKey, categories: categories, expenses: expenses)
            var lines: [String] = []
            if comparison.totalA > 0 {
                let verb = comparison.changeAmount > 0 ? "多花" : (comparison.changeAmount < 0 ? "少花" : "持平")
                let percentText = comparison.changePercent.map { Formatters.percent(abs($0)) } ?? "—"
                lines.append("\(DateHelpers.monthTitle(currentKey))（本月）额外开支 \(Formatters.currency(comparison.totalB))，\(DateHelpers.monthTitle(previousKey))为 \(Formatters.currency(comparison.totalA))。")
                if comparison.changeAmount == 0 {
                    lines.append("两个月支出完全持平。")
                } else {
                    lines.append("本月比上月\(verb) \(Formatters.currency(abs(comparison.changeAmount)))（\(verb)幅 \(percentText)）。")
                }
            } else {
                lines.append("\(DateHelpers.monthTitle(previousKey))没有计入预算的支出记录，无法计算环比；本月额外开支为 \(Formatters.currency(comparison.totalB))。")
            }
            if !comparison.topChanges.isEmpty {
                let changes = comparison.topChanges.map { item in
                    "\(item.categoryName) \(Formatters.signedCurrency(item.change))"
                }.joined(separator: "、")
                lines.append("变化最大的分类：\(changes)。")
            }
            updateAssistant(assistantID) { $0.text = result.isError ? "对比失败：\(result.summary)" : lines.joined(separator: "\n") }
            return
        }

        // 3) 分类构成意图
        let breakdownIntent = ["哪类", "哪个分类", "分类", "占比", "构成", "花得最多", "花最多", "最多的一类"].contains(where: { text.contains($0) })
        if breakdownIntent && !text.contains("最近") && !text.contains("最贵") {
            let result = runTool("get_category_breakdown", ["month": currentKey])
            let breakdown = BudgetService.categorySpending(monthKey: currentKey, categories: categories, expenses: expenses)
            if breakdown.items.isEmpty {
                updateAssistant(assistantID) { $0.text = "\(DateHelpers.monthTitle(currentKey))还没有计入预算的开支记录。" }
            } else {
                let top = breakdown.items.prefix(3).enumerated().map { index, item in
                    "\(index + 1). \(item.name)：\(Formatters.currency(item.amount))（\(item.count) 笔，占比 \(Formatters.percent(item.share * 100))）"
                }.joined(separator: "\n")
                let textOut = "\(DateHelpers.monthTitle(currentKey))计入预算的额外开支共 \(Formatters.currency(breakdown.total))，其中花得最多的分类是：\n\(top)"
                updateAssistant(assistantID) { $0.text = result.isError ? "查询失败：\(result.summary)" : textOut }
            }
            return
        }

        // 4) 账单明细查询意图
        let queryIntent = ["最近", "明细", "最贵", "大额", "top", "列出", "哪几笔", "查一下", "查查", "花了什么", "买了什么", "账单"].contains(where: { text.lowercased().contains($0) })
        let monthOnly = text.contains("本月") || text.contains("这个月")
        let wantBig = text.contains("最贵") || text.contains("大额") || text.lowercased().contains("top")
        let keywordCandidates = ["咖啡", "外卖", "奶茶", "打车", "聚餐", "火锅", "衣服", "订阅", "地铁", "早餐", "午餐"]
        let keyword = keywordCandidates.first(where: { text.contains($0) })
        let interval = DateHelpers.monthInterval(forMonthKey: currentKey)
        if queryIntent {
            var args: [String: Any] = [
                "start_date": DateHelpers.dayString(interval.start),
                "end_date": DateHelpers.dayString(DateHelpers.calendar.date(byAdding: .day, value: 30, to: now) ?? now)
            ]
            if let keyword { args["keyword"] = keyword }
            if wantBig {
                args["sort_by"] = "amount_desc"
                args["limit"] = 5
            } else {
                args["sort_by"] = "date_desc"
                args["limit"] = 5
            }
            let result = runTool("query_expenses", args)
            let reply: String
            if result.isError {
                reply = "查询失败：\(result.summary)"
            } else if let card = result.card {
                let listText = card.kind.listSummary
                reply = listText.isEmpty ? result.summary : listText
            } else {
                reply = result.summary
            }
            updateAssistant(assistantID) { $0.text = reply }
            return
        }

        // 5) 预算状态意图（默认兜底）
        let result = runTool("get_budget_status", ["month": currentKey])
        let summary = BudgetService.summary(monthKey: currentKey, budgets: budgets, expenses: expenses, categories: categories, now: now)
        let cycleLabel = DateHelpers.cycleTitle(currentKey)
        let reply: String
        if summary.totalLimit <= 0 {
            reply = "\(cycleLabel)尚未设置总预算，目前计入预算的开支为 \(Formatters.currency(summary.spent))（\(summary.countedExpenseCount) 笔）。你可以在「预算与设置」中设置月度总预算。"
        } else if summary.remaining < 0 {
            reply = "\(cycleLabel)已经超支 \(Formatters.currency(-summary.remaining))：总预算 \(Formatters.currency(summary.totalLimit))，已支出 \(Formatters.currency(summary.spent))（已用 \(Formatters.percent(summary.usagePercent))）。本周期还剩 \(summary.daysLeft) 天（含今日），建议控制非必要开支。"
        } else {
            reply = "\(cycleLabel)还剩 \(Formatters.currency(summary.remaining)) 可用预算：总预算 \(Formatters.currency(summary.totalLimit))，已支出 \(Formatters.currency(summary.spent))（已用 \(Formatters.percent(summary.usagePercent))，状态：\(summary.status.label)）。\n本周期还剩 \(summary.daysLeft) 天（含今日）。"
        }
        updateAssistant(assistantID) {
            $0.text = result.isError ? "查询失败：\(result.summary)" : reply
        }
    }
}

private extension AgentCard.Kind {
    var listSummary: String {
        switch self {
        case .expenseList(_, let items, let total, let count):
            if count == 0 { return "没有找到符合条件的账单。" }
            let lines = items.prefix(5).map { item in
                "· \(DateHelpers.dayString(item.occurredAt)) \(item.categoryName) \(Formatters.currency(item.amount))\(item.note.isEmpty ? "" : "（\(item.note)）")"
            }.joined(separator: "\n")
            return "共找到 \(count) 笔符合条件的账单，合计 \(Formatters.currency(total))。\(items.isEmpty ? "" : "\n" + lines)"
        default:
            return ""
        }
    }
}
