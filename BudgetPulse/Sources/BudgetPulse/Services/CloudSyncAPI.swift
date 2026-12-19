import Foundation

/// 云端登录会话（本地私有文件持久化）。
struct CloudSession: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var userId: String
    var email: String
}

enum CloudAPIError: LocalizedError {
    case network(String)
    case unauthenticated(String)
    case rateLimited(String)
    case invalidRequest(String)
    case conflict(String)
    case server(String)

    var message: String {
        switch self {
        case .network(let m), .unauthenticated(let m), .rateLimited(let m),
             .invalidRequest(let m), .conflict(let m), .server(let m):
            return m
        }
    }

    var errorDescription: String? { message }

    var isUniqueViolation: Bool {
        if case .conflict(let m) = self {
            return m.lowercased().contains("duplicate key") || m.contains("23505") || m.contains("已存在")
        }
        return false
    }

    var isForeignKeyViolation: Bool {
        if case .conflict(let m) = self {
            return m.lowercased().contains("foreign key") || m.contains("23503")
        }
        return false
    }

    var isUnauthenticated: Bool {
        if case .unauthenticated = self { return true }
        return false
    }
}

/// WorkBuddy 云服务原生客户端：与 Web 端 `workbuddy-cloud-sdk.js` + `cloud.js` 使用完全相同的
/// 认证接口（`/.cloud/auth/v1/*`）与 PostgREST 风格数据库接口（`/.cloud/database/rest/*`）。
final class CloudAPI {
    static let endpoint = "https://budgetpulse.app.workbuddy.host"
    static let publishableKey = "wbpk_jwqpR9mxtPDdtzRU4simsZ_owimN9z2VwS1gpdOo52J8Aynp1KOkGQn"

    private let authBase = CloudAPI.endpoint + "/.cloud/auth"
    private let dbBase = CloudAPI.endpoint + "/.cloud/database/rest"
    private let keyHeader = "x-wb-webapp-access-key"
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 40
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpAdditionalHeaders = ["Accept": "application/json"]
        session = URLSession(configuration: config)
    }

    // MARK: - 底层请求

    private func request(
        method: String,
        url: String,
        token: String? = nil,
        body: Data? = nil,
        headers: [String: String] = [:]
    ) async throws -> Data {
        guard let target = URL(string: url) else {
            throw CloudAPIError.invalidRequest("请求地址不合法")
        }
        var req = URLRequest(url: target)
        req.httpMethod = method
        req.setValue(CloudAPI.publishableKey, forHTTPHeaderField: keyHeader)
        if let token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        for (key, value) in headers {
            req.setValue(value, forHTTPHeaderField: key)
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw CloudAPIError.network("网络连接失败，请检查网络后重试")
        } catch {
            throw CloudAPIError.network("网络连接失败，请检查网络后重试")
        }
        guard let http = response as? HTTPURLResponse else {
            throw CloudAPIError.network("网络响应异常，请稍后重试")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw parseError(status: http.statusCode, data: data)
        }
        return data
    }

    private func parseError(status: Int, data: Data) -> CloudAPIError {
        var message: String?
        var code: String?
        var err: String?
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            code = obj["code"] as? String
            err = obj["error"] as? String
            message = (obj["error_description"] as? String) ?? (obj["message"] as? String) ?? (obj["error"] as? String)
        }
        let raw = (message ?? String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = raw.lowercased()
        if status == 401 || err == "invalid_grant" || code == "invalid_grant" || lower.contains("unauthenticated") || lower.contains("authorization not found") {
            return .unauthenticated("登录状态已失效，请重新登录")
        }
        if status == 429 || code == "rate-limited" {
            return .rateLimited("操作过于频繁，请稍后再试")
        }
        if status == 409 || code == "23505" || lower.contains("duplicate key") {
            return .conflict(raw.isEmpty ? "数据已存在" : raw)
        }
        if status == 400 || status == 422 || code == "invalid_argument" || code == "INVALID_ARGUMENT" {
            return .invalidRequest(raw.isEmpty ? "请求参数不合法" : raw)
        }
        if status == 403 {
            return .server(raw.isEmpty ? "当前操作未被允许" : raw)
        }
        return .server(raw.isEmpty ? "服务暂时不可用，请稍后重试" : raw)
    }

    // MARK: - 认证

    private struct AuthSessionPayload: Decodable {
        let access_token: String
        let refresh_token: String?
        let expires_in: Double?
        let sub: String?
    }

    private struct MePayload: Decodable {
        let sub: String?
        let user_id: String?
        let email: String?
        let name: String?
    }

    private func makeSession(from payload: AuthSessionPayload, fallback: CloudSession?) async throws -> CloudSession {
        var email = fallback?.email ?? ""
        var userId = payload.sub ?? fallback?.userId ?? ""
        // 通过 /v1/user/me 获取权威用户信息；失败时沿用兜底信息
        if let meData = try? await request(method: "GET", url: authBase + "/v1/user/me", token: payload.access_token),
           let me = try? JSONDecoder().decode(MePayload.self, from: meData) {
            if let e = me.email, !e.isEmpty { email = e }
            if let id = me.user_id ?? me.sub, !id.isEmpty { userId = id }
        }
        let expiresIn = payload.expires_in ?? 3600
        return CloudSession(
            accessToken: payload.access_token,
            refreshToken: (payload.refresh_token?.isEmpty == false) ? payload.refresh_token! : (fallback?.refreshToken ?? ""),
            expiresAt: Date().addingTimeInterval(expiresIn),
            userId: userId,
            email: email
        )
    }

    /// 发送邮箱验证码，返回 verificationId 与该邮箱是否为已注册用户。
    func sendOtp(email: String) async throws -> (verificationId: String, isExistingUser: Bool) {
        let body = try JSONSerialization.data(withJSONObject: ["email": email, "usage": "email"])
        let data = try await request(method: "POST", url: authBase + "/v1/verification", body: body)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let verificationId = obj["verification_id"] as? String, !verificationId.isEmpty else {
            throw CloudAPIError.server("验证码发送失败，请稍后重试")
        }
        return (verificationId, obj["is_user"] as? Bool == true)
    }

    /// 校验邮箱验证码，返回一次性 verification_token。
    func verifyOtpCode(verificationId: String, code: String) async throws -> String {
        let body = try JSONSerialization.data(withJSONObject: ["verification_id": verificationId, "verification_code": code])
        let data = try await request(method: "POST", url: authBase + "/v1/verification/verify", body: body)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = obj["verification_token"] as? String, !token.isEmpty else {
            throw CloudAPIError.server("验证码校验失败，请重新获取")
        }
        return token
    }

    /// 已注册用户：使用 verification_token 登录。
    func signIn(email: String, verificationToken: String) async throws -> CloudSession {
        let body = try JSONSerialization.data(withJSONObject: ["username": email, "verification_token": verificationToken])
        let data = try await request(method: "POST", url: authBase + "/v1/signin", body: body)
        let payload = try decodeAuthPayload(data)
        return try await makeSession(from: payload, fallback: CloudSession(accessToken: "", refreshToken: "", expiresAt: .distantPast, userId: "", email: email))
    }

    /// 新用户：邮箱验证通过后自动建号。
    func signUp(email: String, verificationToken: String) async throws -> CloudSession {
        let body = try JSONSerialization.data(withJSONObject: ["email": email, "verification_token": verificationToken])
        let data = try await request(method: "POST", url: authBase + "/v1/signup", body: body)
        let payload = try decodeAuthPayload(data)
        return try await makeSession(from: payload, fallback: CloudSession(accessToken: "", refreshToken: "", expiresAt: .distantPast, userId: "", email: email))
    }

    private func decodeAuthPayload(_ data: Data) throws -> AuthSessionPayload {
        do {
            return try JSONDecoder().decode(AuthSessionPayload.self, from: data)
        } catch {
            throw CloudAPIError.server("登录失败，请重试")
        }
    }

    /// 使用 refresh_token 续期。
    func refresh(session old: CloudSession) async throws -> CloudSession {
        let body = try JSONSerialization.data(withJSONObject: ["grant_type": "refresh_token", "refresh_token": old.refreshToken])
        let data = try await request(method: "POST", url: authBase + "/v1/token", body: body)
        let payload: AuthSessionPayload
        do {
            payload = try JSONDecoder().decode(AuthSessionPayload.self, from: data)
        } catch {
            throw CloudAPIError.unauthenticated("登录状态已失效，请重新登录")
        }
        var fresh = try await makeSession(from: payload, fallback: old)
        if fresh.email.isEmpty { fresh.email = old.email }
        if fresh.userId.isEmpty { fresh.userId = old.userId }
        return fresh
    }

    func signOut(token: String) async {
        let body = Data("{}".utf8)
        _ = try? await request(method: "POST", url: authBase + "/v1/user/signout", token: token, body: body)
    }

    // MARK: - 数据库（账本）

    /// 读取每用户账本修订号（任何增删改都会递增）。
    func revStamp(token: String) async throws -> String {
        let data = try await request(method: "POST", url: dbBase + "/rpc/bp_rev_stamp", token: token, body: Data("{}".utf8))
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let value = Double(text) {
            return "rev:\(Int64(value))"
        }
        if let obj = try? JSONSerialization.jsonObject(with: data) {
            if let array = obj as? [Any], let first = array.first {
                return "rev:\(stampValue(from: first))"
            }
            return "rev:\(stampValue(from: obj))"
        }
        return "rev:\(text)"
    }

    private func stampValue(from any: Any) -> String {
        if let dict = any as? [String: Any] {
            if let value = dict["bp_rev_stamp"] { return "\(value)" }
            if let value = dict["rev"] { return "\(value)" }
        }
        return "\(any)"
    }

    /// 读取完整云端账本（分类 / 账单 / 预算）。
    func fetchAll(token: String) async throws -> CloudSnapshot {
        let catData = try await request(method: "GET", url: dbBase + "/bp_categories?select=*&order=sort_order.asc", token: token)
        let expData = try await request(method: "GET", url: dbBase + "/bp_expenses?select=*&order=occurred_at.desc", token: token)
        let budData = try await request(method: "GET", url: dbBase + "/bp_budgets?select=*", token: token)
        let decoder = JSONDecoder()
        let categories: [CloudCategory]
        let expenses: [CloudExpense]
        let budgets: [CloudBudget]
        do {
            categories = try decoder.decode([CloudCategory].self, from: catData)
            expenses = try decoder.decode([CloudExpense].self, from: expData)
            budgets = try decoder.decode([CloudBudget].self, from: budData)
        } catch {
            throw CloudAPIError.server("云端数据解析失败，请稍后重试")
        }
        var snapshot = CloudSnapshot()
        for item in categories { snapshot.categories[item.id] = item }
        for item in expenses { snapshot.expenses[item.id] = item }
        for item in budgets where Self.isMonthKey(item.month) { snapshot.budgets[item.month] = item }
        return snapshot
    }

    static func isMonthKey(_ value: String) -> Bool {
        guard value.count == 7 else { return false }
        let parts = value.split(separator: "-")
        guard parts.count == 2, parts[0].count == 4, parts[1].count == 2,
              Int(parts[0]) != nil, let month = Int(parts[1]), (1...12).contains(month) else { return false }
        return value.allSatisfy { $0.isNumber || $0 == "-" }
    }

    private func dumps<T: Encodable>(_ rows: [T]) throws -> Data {
        do {
            return try JSONEncoder().encode(rows)
        } catch {
            throw CloudAPIError.invalidRequest("数据编码失败")
        }
    }

    private static let upsertHeaders = ["Prefer": "resolution=merge-duplicates,return=minimal"]

    func upsertCategories(_ rows: [CloudCategory], token: String) async throws {
        for row in rows {
            let body = try dumps([row])
            _ = try await request(method: "POST", url: dbBase + "/bp_categories?on_conflict=id", token: token, body: body, headers: Self.upsertHeaders)
        }
    }

    func upsertExpenses(_ rows: [CloudExpense], token: String) async throws {
        for chunk in rows.chunked(into: 80) {
            let body = try dumps(chunk)
            _ = try await request(method: "POST", url: dbBase + "/bp_expenses?on_conflict=id", token: token, body: body, headers: Self.upsertHeaders)
        }
    }

    func upsertBudgets(_ rows: [CloudBudget], token: String) async throws {
        for row in rows {
            let body = try dumps([row])
            _ = try await request(method: "POST", url: dbBase + "/bp_budgets?on_conflict=owner_id,month", token: token, body: body, headers: Self.upsertHeaders)
        }
    }

    func deleteExpense(id: String, token: String) async throws {
        _ = try await request(method: "DELETE", url: dbBase + "/bp_expenses?id=eq.\(id)", token: token)
    }

    func deleteBudget(month: String, token: String) async throws {
        _ = try await request(method: "DELETE", url: dbBase + "/bp_budgets?month=eq.\(month)", token: token)
    }

    func deleteCategory(id: String, token: String) async throws {
        _ = try await request(method: "DELETE", url: dbBase + "/bp_categories?id=eq.\(id)", token: token)
    }
}

extension Array {
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0, !isEmpty else { return isEmpty ? [] : [self] }
        var chunks: [[Element]] = []
        var index = 0
        while index < count {
            let end = Swift.min(index + size, count)
            chunks.append(Array(self[index..<end]))
            index = end
        }
        return chunks
    }
}
