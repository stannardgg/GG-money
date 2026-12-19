import Foundation

/// API Key 本地安全存取：保存在本机应用支持目录的私有文件（权限 0600，仅当前用户可读），
/// 避免 Ad-hoc 签名重编译后触发 macOS 钥匙串反复弹窗要求输入密码。
enum KeychainHelper {
    static let service = "com.budgetpulse.app"
    static let llmAccount = "llm.apiKey"

    private static var storeURL: URL {
        AppSupportPaths.directory.appendingPathComponent(".api_keys.json")
    }

    private static func loadStore() -> [String: String] {
        guard let data = try? Data(contentsOf: storeURL),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return dict
    }

    @discardableResult
    private static func persistStore(_ dict: [String: String]) -> Bool {
        do {
            let data = try JSONEncoder().encode(dict)
            try data.write(to: storeURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storeURL.path)
            return true
        } catch {
            NSLog("[BudgetPulse] API Key 存储失败：\(error.localizedDescription)")
            return false
        }
    }

    @discardableResult
    static func save(_ value: String, account: String = llmAccount) -> Bool {
        var dict = loadStore()
        if value.isEmpty {
            dict.removeValue(forKey: account)
        } else {
            dict[account] = value
        }
        return persistStore(dict)
    }

    static func read(account: String = llmAccount) -> String? {
        let value = loadStore()[account]
        return (value?.isEmpty == false) ? value : nil
    }

    static func delete(account: String = llmAccount) {
        var dict = loadStore()
        dict.removeValue(forKey: account)
        _ = persistStore(dict)
    }

    static func exists(account: String = llmAccount) -> Bool {
        !(read(account: account) ?? "").isEmpty
    }
}
