import Foundation
import Network
import Observation

/// 通道 B：可选本地 MCP Server（Streamable HTTP / JSON-RPC 2.0），仅监听 127.0.0.1，供 Claude Desktop、Cursor 等外部 Agent 调用只读账本工具。
/// 端点：POST http://127.0.0.1:<port>/mcp
@MainActor
@Observable
final class MCPServer {
    static let shared = MCPServer()

    private(set) var isRunning = false
    private(set) var port: UInt16 = 8765
    private(set) var lastError: String?
    private(set) var requestCount: Int = 0

    private var listener: NWListener?
    private var tools: LedgerToolRegistry?

    func configure(tools: LedgerToolRegistry) {
        self.tools = tools
    }

    var endpoint: String { "http://127.0.0.1:\(port)/mcp" }

    func start(port: UInt16) {
        stop()
        self.lastError = nil
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            lastError = "端口号无效"
            return
        }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)
        do {
            let newListener = try NWListener(using: params)
            newListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.isRunning = true
                        self.port = port
                        self.lastError = nil
                    case .failed(let error):
                        self.isRunning = false
                        self.lastError = "监听失败：\(error.localizedDescription)"
                        self.listener?.cancel()
                        self.listener = nil
                    case .cancelled:
                        self.isRunning = false
                    default:
                        break
                    }
                }
            }
            newListener.newConnectionHandler = { [weak self] connection in
                connection.start(queue: .global(qos: .userInitiated))
                self?.receive(on: connection, buffer: Data())
            }
            newListener.start(queue: .global(qos: .userInitiated))
            listener = newListener
        } catch {
            lastError = "无法启动 MCP 服务：\(error.localizedDescription)"
            isRunning = false
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
    }

    // MARK: - HTTP 接入

    nonisolated private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { connection.cancel(); return }
            var accumulated = buffer
            if let data { accumulated.append(data) }

            if let request = Self.parseHTTPRequest(accumulated) {
                Task { @MainActor in
                    let responseBody = self.handleHTTP(method: request.method, path: request.path, body: request.body)
                    let responseData = Self.makeHTTPResponse(status: responseBody.status, body: responseBody.body)
                    connection.send(content: responseData, completion: .contentProcessed { _ in
                        connection.cancel()
                    })
                }
                return
            }
            if isComplete || error != nil || accumulated.count > 2_000_000 {
                connection.cancel()
                return
            }
            self.receive(on: connection, buffer: accumulated)
        }
    }

    nonisolated private static func parseHTTPRequest(_ data: Data) -> (method: String, path: String, body: Data)? {
        guard let headerEnd = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let headerText = String(data: data[data.startIndex..<headerEnd.lowerBound], encoding: .utf8) ?? ""
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        let method = String(parts[0])
        let path = String(parts[1])
        var contentLength = 0
        for line in lines.dropFirst() {
            let lower = line.lowercased()
            if lower.hasPrefix("content-length:") {
                contentLength = Int(line.split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces) ?? "0") ?? 0
            }
        }
        let bodyStart = headerEnd.upperBound
        let available = data.count - (bodyStart - data.startIndex)
        guard available >= contentLength else { return nil }
        let body = data.subdata(in: bodyStart..<(bodyStart + contentLength))
        return (method, path, body)
    }

    nonisolated private static func makeHTTPResponse(status: Int, body: Data) -> Data {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 202: reason = "Accepted"
        case 400: reason = "Bad Request"
        case 404: reason = "Not Found"
        default: reason = "OK"
        }
        var header = "HTTP/1.1 \(status) \(reason)\r\n"
        header += "Content-Type: application/json; charset=utf-8\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Connection: close\r\n"
        header += "Access-Control-Allow-Origin: *\r\n\r\n"
        var response = Data(header.utf8)
        response.append(body)
        return response
    }

    private func handleHTTP(method: String, path: String, body: Data) -> (status: Int, body: Data) {
        if method == "GET" {
            let info: [String: Any] = [
                "name": "BudgetPulse MCP Server",
                "endpoint": endpoint,
                "usage": "POST JSON-RPC 2.0（initialize / tools/list / tools/call）到此端点"
            ]
            return (200, (try? JSONSerialization.data(withJSONObject: info)) ?? Data())
        }
        guard method == "POST", path.hasPrefix("/mcp") || path == "/" else {
            return (404, Data("{\"error\":\"not found\"}".utf8))
        }
        guard let request = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            return (400, Data("{\"jsonrpc\":\"2.0\",\"error\":{\"code\":-32700,\"message\":\"Parse error\"},\"id\":null}".utf8))
        }
        requestCount += 1
        guard let response = handleRPC(request) else {
            // 通知（无 id）无需响应体
            return (202, Data())
        }
        let data = (try? JSONSerialization.data(withJSONObject: response, options: [.withoutEscapingSlashes])) ?? Data()
        return (200, data)
    }

    // MARK: - JSON-RPC 方法

    private func handleRPC(_ request: [String: Any]) -> [String: Any]? {
        let method = request["method"] as? String ?? ""
        let id = request["id"]
        let hasID = id != nil

        func success(_ result: Any) -> [String: Any] {
            ["jsonrpc": "2.0", "id": id ?? NSNull(), "result": result]
        }
        func failure(_ code: Int, _ message: String) -> [String: Any] {
            ["jsonrpc": "2.0", "id": id ?? NSNull(), "error": ["code": code, "message": message]]
        }

        if method.hasPrefix("notifications/") && !hasID {
            return nil
        }

        switch method {
        case "initialize":
            return success([
                "protocolVersion": "2025-03-26",
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "budgetpulse", "version": "1.0.0"],
                "instructions": "BudgetPulse 本地账本：可查询本月剩余预算（get_budget_status）、账单明细（query_expenses）、分类构成（get_category_breakdown）与月度对比（compare_monthly_spending）。"
            ])

        case "ping":
            return success([:])

        case "tools/list":
            guard let tools else { return failure(-32603, "工具集尚未初始化") }
            let list: [[String: Any]] = tools.definitions().map { def in
                [
                    "name": def.name,
                    "description": def.description,
                    "inputSchema": def.parameters
                ]
            }
            return success(["tools": list])

        case "tools/call":
            guard let tools else { return failure(-32603, "工具集尚未初始化") }
            guard let params = request["params"] as? [String: Any],
                  let name = params["name"] as? String else {
                return failure(-32602, "缺少 params.name")
            }
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            let argsJSON = LedgerToolRegistry.encodeJSON(arguments)
            let result = tools.execute(name: name, argumentsJSON: argsJSON)
            return success([
                "content": [["type": "text", "text": result.json]],
                "isError": result.isError
            ])

        default:
            return failure(-32601, "Method not found: \(method)")
        }
    }
}
