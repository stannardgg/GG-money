import Foundation

// MARK: - LLM 消息与工具协议

enum LLMRole: String {
    case system, user, assistant, tool
}

struct LLMToolCall: Identifiable, Equatable {
    let id: String
    var name: String
    var argumentsJSON: String
}

struct LLMMessage: Identifiable {
    let id = UUID()
    var role: LLMRole
    var content: String
    var toolCalls: [LLMToolCall] = []
    var toolCallID: String? = nil
    var name: String? = nil
}

struct LLMToolDefinition {
    let name: String
    let description: String
    let parameters: [String: Any]
}

enum LLMStreamEvent {
    case textDelta(String)
    case toolCalls([LLMToolCall])
    case completed(finishReason: String?)
}

enum LLMError: LocalizedError {
    case notConfigured
    case invalidURL(String)
    case http(Int, String)
    case decoding(String)
    case emptyResponse
    case cancelled

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "尚未配置模型接口（Base URL / 模型名称 / API Key）"
        case .invalidURL(let url): return "接口地址无效：\(url)"
        case .http(let code, let detail): return Self.friendlyHTTPMessage(code: code, detail: detail)
        case .decoding(let msg): return "响应解析失败：\(msg)"
        case .emptyResponse: return "模型没有返回任何内容"
        case .cancelled: return "已停止生成"
        }
    }

    static func friendlyHTTPMessage(code: Int, detail: String) -> String {
        let hint: String
        switch code {
        case 401: hint = "API Key 无效或已过期"
        case 403: hint = "没有访问该模型的权限"
        case 404: hint = "接口地址或模型名称不正确"
        case 429: hint = "请求过于频繁或账户余额不足"
        case 500...599: hint = "模型服务暂时不可用，请稍后重试"
        default: hint = "请求失败"
        }
        let snippet = detail.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let limited = String(snippet.prefix(220))
        return limited.isEmpty ? "\(hint)（HTTP \(code)）" : "\(hint)（HTTP \(code)）：\(limited)"
    }
}

/// 模型提供商抽象协议：解耦模型提供商与本地账单查询工具。
protocol LLMProvider {
    func streamChat(messages: [LLMMessage], tools: [LLMToolDefinition]) async throws -> AsyncThrowingStream<LLMStreamEvent, Error>
    func testConnection() async throws -> String
}
