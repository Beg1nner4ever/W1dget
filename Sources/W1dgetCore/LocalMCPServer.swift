import Foundation
import Network

public final class LocalMCPServer: @unchecked Sendable {
    public let port: UInt16

    private let store: WidgetStore
    private let trustPolicyStore: TrustPolicyStore
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "app.w1dget.mcp")

    public init(port: UInt16 = 47631, store: WidgetStore, trustPolicyStore: TrustPolicyStore) {
        self.port = port
        self.store = store
        self.trustPolicyStore = trustPolicyStore
    }

    public func start() throws {
        let listener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: port)!)
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    public func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1_000_000) { [weak self] data, _, _, _ in
            guard let self, let data, !data.isEmpty else {
                connection.cancel()
                return
            }

            let body = self.extractHTTPBody(from: data)
            let responseBody = self.handleJSONRPC(body)
            let response = self.httpResponse(json: responseBody)
            connection.send(content: response, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }

    private func extractHTTPBody(from data: Data) -> Data {
        guard let request = String(data: data, encoding: .utf8),
              let range = request.range(of: "\r\n\r\n") else {
            return data
        }
        return Data(request[range.upperBound...].utf8)
    }

    private func handleJSONRPC(_ data: Data) -> Data {
        do {
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return jsonError(id: nil, code: -32600, message: "Invalid request")
            }

            let id = object["id"]
            let method = object["method"] as? String ?? ""
            let params = object["params"] as? [String: Any] ?? [:]

            switch method {
            case "initialize":
                return jsonResult(id: id, result: [
                    "protocolVersion": "2025-03-26",
                    "capabilities": ["tools": [:]],
                    "serverInfo": ["name": "w1dget", "version": "0.1.0"],
                    "instructions": "Use W1dget tools to create compact local desktop widgets. Prefer visual-only direct publish. Request permission before location, files, network domains, connectors, shell, background refresh changes, or outside-world actions."
                ])
            case "notifications/initialized":
                return Data()
            case "ping":
                return jsonResult(id: id, result: [:])
            case "tools/list":
                return jsonResult(id: id, result: ["tools": toolSchemas()])
            case "tools/call":
                let toolName = params["name"] as? String ?? ""
                let arguments = params["arguments"] as? [String: Any] ?? [:]
                return jsonResult(id: id, result: callTool(named: toolName, arguments: arguments))
            default:
                return jsonError(id: id, code: -32601, message: "Unknown method: \(method)")
            }
        } catch {
            return jsonError(id: nil, code: -32700, message: error.localizedDescription)
        }
    }

    private func callTool(named name: String, arguments: [String: Any]) -> [String: Any] {
        do {
            switch name {
            case "w1dget_ping":
                return textResult("pong")
            case "w1dget_get_capabilities":
                return textResult("Can create, list, preview, publish, update, and delete local web widget bundles. Direct publish follows the user's trust policy.")
            case "w1dget_list_widgets":
                let widgets = try store.loadWidgets().map { record in
                    [
                        "id": record.id,
                        "name": record.manifest.name,
                        "published": record.state.isPublished,
                        "visible": record.state.isVisible,
                        "permissions": record.manifest.requestedPermissions.map { $0.id.rawValue }
                    ] as [String: Any]
                }
                return jsonTextResult(widgets)
            case "w1dget_create_widget":
                let id = string(arguments["id"], fallback: "agent-widget")
                let name = string(arguments["name"], fallback: id)
                let html = arguments["html"] as? String
                let css = arguments["css"] as? String
                let summary = string(arguments["summary"], fallback: "")
                let permissions = permissionRequests(from: arguments["permissions"])
                let record = try store.createWidget(id: id, name: name, html: html, css: css, summary: summary, requestedPermissions: permissions)
                return textResult("Created \(record.id) at \(record.bundleURL.path)")
            case "w1dget_preview_widget":
                let id = string(arguments["id"], fallback: "")
                let record = try store.loadWidget(id: id)
                return textResult("Preview available at \(record.entryURL.path)")
            case "w1dget_publish_widget":
                let id = string(arguments["id"], fallback: "")
                let record = try store.publish(id: id, trustPolicy: trustPolicyStore.load(), force: false)
                return textResult("Published \(record.id)")
            case "w1dget_update_widget":
                let id = string(arguments["id"], fallback: "")
                let html = arguments["html"] as? String
                let css = arguments["css"] as? String
                let record = try store.updateWidgetFiles(id: id, html: html, css: css)
                return textResult("Updated \(record.id)")
            case "w1dget_request_permission":
                let id = string(arguments["id"], fallback: "")
                return textResult("Permission requested for \(id). Open W1dget > Trust or approve the widget in the gallery.")
            case "w1dget_delete_widget":
                let id = string(arguments["id"], fallback: "")
                try store.delete(id: id)
                return textResult("Deleted \(id)")
            default:
                return textResult("Unknown tool: \(name)", isError: true)
            }
        } catch {
            return textResult(error.localizedDescription, isError: true)
        }
    }

    private func permissionRequests(from value: Any?) -> [WidgetPermissionRequest] {
        guard let raw = value as? [String] else {
            return []
        }

        return raw.compactMap { item in
            WidgetPermissionKind(rawValue: item).map {
                WidgetPermissionRequest(id: $0, reason: "Requested by agent-created widget.")
            }
        }
    }

    private func toolSchemas() -> [[String: Any]] {
        [
            tool("w1dget_ping", "Check whether W1dget is reachable."),
            tool("w1dget_get_capabilities", "Describe what W1dget can do."),
            tool("w1dget_list_widgets", "List installed widgets."),
            tool("w1dget_create_widget", "Create a local .w1dget bundle.", properties: [
                "id": ["type": "string"],
                "name": ["type": "string"],
                "summary": ["type": "string"],
                "html": ["type": "string"],
                "css": ["type": "string"],
                "permissions": ["type": "array", "items": ["type": "string"]]
            ], required: ["id", "name"]),
            tool("w1dget_preview_widget", "Return preview information for a widget.", properties: ["id": ["type": "string"]], required: ["id"]),
            tool("w1dget_publish_widget", "Publish a widget if allowed by the user's trust policy.", properties: ["id": ["type": "string"]], required: ["id"]),
            tool("w1dget_update_widget", "Update widget HTML and CSS.", properties: ["id": ["type": "string"], "html": ["type": "string"], "css": ["type": "string"]], required: ["id"]),
            tool("w1dget_request_permission", "Ask the user to approve permissions.", properties: ["id": ["type": "string"]], required: ["id"]),
            tool("w1dget_delete_widget", "Delete a local widget bundle.", properties: ["id": ["type": "string"]], required: ["id"])
        ]
    }

    private func tool(_ name: String, _ description: String, properties: [String: Any] = [:], required: [String] = []) -> [String: Any] {
        [
            "name": name,
            "description": description,
            "inputSchema": [
                "type": "object",
                "properties": properties,
                "required": required
            ]
        ]
    }

    private func textResult(_ text: String, isError: Bool = false) -> [String: Any] {
        [
            "content": [["type": "text", "text": text]],
            "isError": isError
        ]
    }

    private func jsonTextResult(_ value: Any) -> [String: Any] {
        let data = (try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])) ?? Data("[]".utf8)
        return textResult(String(data: data, encoding: .utf8) ?? "[]")
    }

    private func string(_ value: Any?, fallback: String) -> String {
        (value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fallback
    }

    private func jsonResult(id: Any?, result: Any) -> Data {
        json([
            "jsonrpc": "2.0",
            "id": id ?? NSNull(),
            "result": result
        ])
    }

    private func jsonError(id: Any?, code: Int, message: String) -> Data {
        json([
            "jsonrpc": "2.0",
            "id": id ?? NSNull(),
            "error": ["code": code, "message": message]
        ])
    }

    private func json(_ object: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data()
    }

    private func httpResponse(json body: Data) -> Data {
        let headers = """
        HTTP/1.1 200 OK\r
        Content-Type: application/json\r
        Content-Length: \(body.count)\r
        Connection: close\r
        \r

        """
        return Data(headers.utf8) + body
    }
}
