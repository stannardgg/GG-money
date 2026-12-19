import Foundation

/// OpenAI 兼容协议的通用模型提供商：支持 OpenAI / DeepSeek / Gemini(OpenAI 兼容) / Ollama / 任意兼容网关。
/// 采用 SSE 流式输出降低首字延迟，并在单次流中聚合增量式 tool_calls。
final class OpenAICompatibleProvider: LLMProvider {
    let config: LLMConfig
    private let session: URLSession

    init(config: LLMConfig) {
        self.config = config
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 90
        cfg.timeoutIntervalForResource = 300
        cfg.waitsForConnectivity = false
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: cfg)
    }

    // MARK: - 请求构造

    private func encodeMessage(_ message: LLMMessage) -> [String: Any] {
        switch message.role {
        case .system:
            return ["role": "system", "content": message.content]
        case .user:
            return ["role": "user", "content": message.content]
        case .assistant:
            var dict: [String: Any] = ["role": "assistant", "content": message.content]
            if !message.toolCalls.isEmpty {
                dict["tool_calls"] = message.toolCalls.map { call in
                    [
                        "id": call.id,
                        "type": "function",
                        "function": [
                            "name": call.name,
                            "arguments": call.argumentsJSON.isEmpty ? "{}" : call.argumentsJSON
                        ]
                    ] as [String: Any]
                }
            }
            return dict
        case .tool:
            return [
                "role": "tool",
                "tool_call_id": message.toolCallID ?? "",
                "content": message.content
            ]
        }
    }

    private func makeRequest(messages: [LLMMessage], tools: [LLMToolDefinition], stream: Bool, maxTokens: Int? = nil) throws -> URLRequest {
        guard let url = config.chatCompletionsURL else {
            throw LLMError.invalidURL(config.baseURL)
        }
        guard !config.trimmedModel.isEmpty else {
            throw LLMError.notConfigured
        }
        var body: [String: Any] = [
            "model": config.trimmedModel,
            "messages": messages.map(encodeMessage),
            "stream": stream,
            "temperature": 0.2
        ]
        if !tools.isEmpty {
            body["tools"] = tools.map { tool -> [String: Any] in
                [
                    "type": "function",
                    "function": [
                        "name": tool.name,
                        "description": tool.description,
                        "parameters": tool.parameters
                    ] as [String: Any]
                ]
            }
            body["tool_choice"] = "auto"
        }
        if let maxTokens { body["max_tokens"] = maxTokens }

        var request = URLRequest(url: url, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !config.trimmedAPIKey.isEmpty {
            request.setValue("Bearer \(config.trimmedAPIKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])
        return request
    }

    // MARK: - 流式对话

    func streamChat(messages: [LLMMessage], tools: [LLMToolDefinition]) async throws -> AsyncThrowingStream<LLMStreamEvent, Error> {
        let request = try makeRequest(messages: messages, tools: tools, stream: true)
        let session = self.session
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw LLMError.emptyResponse
                    }
                    guard (200...299).contains(http.statusCode) else {
                        var data = Data()
                        for try await byte in bytes {
                            data.append(byte)
                            if data.count > 6000 { break }
                        }
                        let text = String(data: data, encoding: .utf8) ?? ""
                        throw LLMError.http(http.statusCode, text)
                    }
                    let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
                    if contentType.contains("text/event-stream") || contentType.isEmpty {
                        try await self.consumeSSE(bytes: bytes, continuation: continuation)
                    } else {
                        var data = Data()
                        for try await byte in bytes { data.append(byte) }
                        self.consumeFullJSON(data: data, continuation: continuation)
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch let error as URLError where error.code == .cancelled {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func consumeSSE(
        bytes: URLSession.AsyncBytes,
        continuation: AsyncThrowingStream<LLMStreamEvent, Error>.Continuation
    ) async throws {
        var accumulated: [Int: (id: String, name: String, args: String)] = [:]

        for try await rawLine in bytes.lines {
            if Task.isCancelled { return }
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload.isEmpty { continue }
            if payload == "[DONE]" { break }
            guard let data = payload.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }

            if let errorObj = obj["error"] as? [String: Any] {
                let message = (errorObj["message"] as? String) ?? "模型服务返回错误"
                throw LLMError.decoding(message)
            }
            guard let choices = obj["choices"] as? [[String: Any]], let first = choices.first else { continue }

            if let delta = first["delta"] as? [String: Any] {
                if let content = delta["content"] as? String, !content.isEmpty {
                    continuation.yield(.textDelta(content))
                }
                if let toolCalls = delta["tool_calls"] as? [[String: Any]] {
                    for tc in toolCalls {
                        let index = (tc["index"] as? Int) ?? 0
                        var acc = accumulated[index] ?? (id: "", name: "", args: "")
                        if let id = tc["id"] as? String, !id.isEmpty { acc.id = id }
                        if let fn = tc["function"] as? [String: Any] {
                            if let name = fn["name"] as? String { acc.name += name }
                            if let args = fn["arguments"] as? String {
                                acc.args += args
                            } else if let argsObj = fn["arguments"] as? [String: Any],
                                      let d = try? JSONSerialization.data(withJSONObject: argsObj),
                                      let s = String(data: d, encoding: .utf8) {
                                acc.args += s
                            }
                        }
                        accumulated[index] = acc
                    }
                }
            }
        }

        if !accumulated.isEmpty {
            let calls: [LLMToolCall] = accumulated.keys.sorted().compactMap { idx in
                guard let item = accumulated[idx], !item.name.isEmpty else { return nil }
                let id = item.id.isEmpty ? "call_\(idx)_\(UUID().uuidString.prefix(8))" : item.id
                let args = item.args.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "{}" : item.args
                return LLMToolCall(id: id, name: item.name, argumentsJSON: args)
            }
            if !calls.isEmpty {
                continuation.yield(.toolCalls(calls))
            }
        }
        continuation.yield(.completed(finishReason: nil))
    }

    private func consumeFullJSON(data: Data, continuation: AsyncThrowingStream<LLMStreamEvent, Error>.Continuation) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            continuation.yield(.completed(finishReason: nil))
            return
        }
        if let errorObj = obj["error"] as? [String: Any] {
            let message = (errorObj["message"] as? String) ?? "模型服务返回错误"
            continuation.finish(throwing: LLMError.decoding(message))
            return
        }
        if let choices = obj["choices"] as? [[String: Any]], let first = choices.first,
           let message = first["message"] as? [String: Any] {
            if let content = message["content"] as? String, !content.isEmpty {
                continuation.yield(.textDelta(content))
            }
            if let toolCalls = message["tool_calls"] as? [[String: Any]] {
                let calls: [LLMToolCall] = toolCalls.enumerated().compactMap { index, tc in
                    guard let fn = tc["function"] as? [String: Any], let name = fn["name"] as? String else { return nil }
                    let id = (tc["id"] as? String) ?? "call_\(index)"
                    let args: String
                    if let s = fn["arguments"] as? String {
                        args = s
                    } else if let obj = fn["arguments"], let d = try? JSONSerialization.data(withJSONObject: obj) {
                        args = String(data: d, encoding: .utf8) ?? "{}"
                    } else {
                        args = "{}"
                    }
                    return LLMToolCall(id: id, name: name, argumentsJSON: args)
                }
                if !calls.isEmpty { continuation.yield(.toolCalls(calls)) }
            }
            continuation.yield(.completed(finishReason: first["finish_reason"] as? String))
        } else {
            continuation.yield(.completed(finishReason: nil))
        }
    }

    // MARK: - 连通性测试

    func testConnection() async throws -> String {
        let ping = [LLMMessage(role: .user, content: "请只回复四个字：连接成功")]
        let request = try makeRequest(messages: ping, tools: [], stream: false, maxTokens: 24)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw LLMError.emptyResponse }
        let text = String(data: data, encoding: .utf8) ?? ""
        guard (200...299).contains(http.statusCode) else {
            throw LLMError.http(http.statusCode, text)
        }
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let choices = obj["choices"] as? [[String: Any]],
           let first = choices.first,
           let message = first["message"] as? [String: Any],
           let content = message["content"] as? String,
           !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return content.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return "连接成功"
    }
}
