import Foundation

/// 云端模型预设（均通过 OpenAI 兼容的 /chat/completions 协议访问，含 Gemini 与本地 Ollama）。
enum LLMPreset: String, CaseIterable, Identifiable {
    case deepseek
    case openai
    case gemini
    case ollama
    case custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .deepseek: return "DeepSeek"
        case .openai: return "OpenAI"
        case .gemini: return "Gemini（OpenAI 兼容）"
        case .ollama: return "Ollama 本地模型"
        case .custom: return "自定义（OpenAI 兼容）"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .deepseek: return "https://api.deepseek.com/v1"
        case .openai: return "https://api.openai.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .ollama: return "http://localhost:11434/v1"
        case .custom: return ""
        }
    }

    var defaultModel: String {
        switch self {
        case .deepseek: return "deepseek-chat"
        case .openai: return "gpt-4o-mini"
        case .gemini: return "gemini-2.5-flash"
        case .ollama: return "qwen2.5:7b"
        case .custom: return ""
        }
    }

    var requiresAPIKey: Bool {
        switch self {
        case .deepseek, .openai, .gemini: return true
        case .ollama, .custom: return false
        }
    }

    var hint: String {
        switch self {
        case .deepseek: return "在 platform.deepseek.com 创建 API Key，模型如 deepseek-chat / deepseek-reasoner"
        case .openai: return "OpenAI 官方接口，需在 platform.openai.com 创建 API Key"
        case .gemini: return "使用 Gemini 的 OpenAI 兼容端点，API Key 来自 Google AI Studio"
        case .ollama: return "需本机运行 Ollama（ollama serve），例如 qwen2.5:7b / llama3.1:8b，无需 API Key"
        case .custom: return "任意 OpenAI 兼容网关（如 OneAPI / LiteLLM / OpenRouter），地址需包含 /v1 前缀"
        }
    }
}

/// 云端大模型配置。API Key 只在内存与 Keychain 中出现，不写入 UserDefaults。
struct LLMConfig {
    var preset: LLMPreset
    var baseURL: String
    var model: String
    var apiKey: String

    static func load() -> LLMConfig {
        let defaults = UserDefaults.standard
        let presetRaw = defaults.string(forKey: AppStorageKeys.llmPreset) ?? LLMPreset.deepseek.rawValue
        let preset = LLMPreset(rawValue: presetRaw) ?? .deepseek
        let baseURL = defaults.string(forKey: AppStorageKeys.llmBaseURL) ?? preset.defaultBaseURL
        let model = defaults.string(forKey: AppStorageKeys.llmModel) ?? preset.defaultModel
        let key = KeychainHelper.read() ?? ""
        return LLMConfig(preset: preset, baseURL: baseURL, model: model, apiKey: key)
    }

    func save() {
        let defaults = UserDefaults.standard
        defaults.set(preset.rawValue, forKey: AppStorageKeys.llmPreset)
        defaults.set(baseURL.trimmingCharacters(in: .whitespacesAndNewlines), forKey: AppStorageKeys.llmBaseURL)
        defaults.set(model.trimmingCharacters(in: .whitespacesAndNewlines), forKey: AppStorageKeys.llmModel)
        KeychainHelper.save(apiKey.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// 离线规则兜底是否开启（默认开启）
    static var offlineFallbackEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: AppStorageKeys.llmOfflineFallback) == nil { return true }
            return UserDefaults.standard.bool(forKey: AppStorageKeys.llmOfflineFallback)
        }
        set { UserDefaults.standard.set(newValue, forKey: AppStorageKeys.llmOfflineFallback) }
    }

    var trimmedBaseURL: String { baseURL.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedModel: String { model.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedAPIKey: String { apiKey.trimmingCharacters(in: .whitespacesAndNewlines) }

    var missingKey: Bool {
        preset.requiresAPIKey && trimmedAPIKey.isEmpty
    }

    var canRequestCloud: Bool {
        !trimmedBaseURL.isEmpty && !trimmedModel.isEmpty && !missingKey
    }

    /// 规范化后的 chat/completions 地址
    var chatCompletionsURL: URL? {
        var base = trimmedBaseURL
        while base.hasSuffix("/") { base.removeLast() }
        guard !base.isEmpty else { return nil }
        if base.hasSuffix("/chat/completions") {
            return URL(string: base)
        }
        return URL(string: base + "/chat/completions")
    }

    /// 展示用脱敏 Key
    var maskedKey: String {
        let key = trimmedAPIKey
        guard key.count > 8 else { return key.isEmpty ? "未设置" : String(repeating: "•", count: key.count) }
        return "\(key.prefix(4))••••••\(key.suffix(4))"
    }
}
