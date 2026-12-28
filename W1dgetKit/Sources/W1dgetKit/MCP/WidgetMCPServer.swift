import Foundation

/// MCP (Model Context Protocol) server that lets any AI client design widgets.
///
/// W1dget doesn't call a model itself. The client's model writes the WidgetSpec;
/// this server saves it, fetches its data, and reports unresolved bindings together
/// with real response samples, so the model can repair the spec on its own.
///
/// Transport-agnostic: `handle(_:)` takes one JSON-RPC message (or batch) and returns
/// the reply. `MCPHTTPServer` serves it over Streamable HTTP; the CLI serves it over stdio.
public final class WidgetMCPServer: Sendable {
    public static let protocolVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    /// The app's version, or "dev" for a plain package build.
    public static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"

    public let store: SpecStore
    let resolver: DataResolver
    var secrets: SecretStore { resolver.secrets }
    let drawing: Drawing
    /// Called after a widget is created, updated or deleted, with the affected id.
    let onChange: @Sendable (UUID?) async -> Void
    /// A warning about the environment (such as a stale widget extension) appended to results
    /// that render or save widgets, so the client knows the desktop may not match.
    let statusNote: @Sendable () async -> String?
    /// Called with the name a client gives itself when it connects.
    let onClient: @Sendable (String) async -> Void

    public init(store: SpecStore, resolver: DataResolver = DataResolver(), drawing: Drawing = .inProcess,
                statusNote: @escaping @Sendable () async -> String? = { nil },
                onClient: @escaping @Sendable (String) async -> Void = { _ in },
                onChange: @escaping @Sendable (UUID?) async -> Void = { _ in }) {
        self.store = store
        self.resolver = resolver
        self.drawing = drawing
        self.statusNote = statusNote
        self.onClient = onClient
        self.onChange = onChange
    }

    // MARK: - JSON-RPC

    struct RPCError: Error {
        var code: Int
        var message: String
    }

    /// Handles a JSON-RPC message or batch. Returns nil when there's nothing to send back
    /// (notifications and client responses).
    public func handle(_ data: Data, scope: ToolScope? = nil) async -> Data? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else {
            return Self.encode(Self.errorResponse(id: NSNull(), code: -32700, message: "Parse error"))
        }
        if let batch = obj as? [Any] {
            var replies: [Any] = []
            for message in batch {
                if let reply = await handleMessage(message, scope: scope) { replies.append(reply) }
            }
            return replies.isEmpty ? nil : Self.encode(replies)
        }
        return await handleMessage(obj, scope: scope).map(Self.encode)
    }

    func handleMessage(_ obj: Any, scope: ToolScope? = nil) async -> [String: Any]? {
        guard let msg = obj as? [String: Any] else {
            return Self.errorResponse(id: NSNull(), code: -32600, message: "Invalid Request")
        }
        guard let method = msg["method"] as? String else {
            // A response to a server request (we never send any): nothing to do.
            if msg["result"] != nil || msg["error"] != nil { return nil }
            return Self.errorResponse(id: msg["id"] ?? NSNull(), code: -32600, message: "Invalid Request")
        }
        // Notifications (initialized, cancelled, …) carry no id and get no reply.
        guard let id = msg["id"], !(id is NSNull) else { return nil }
        let params = msg["params"] as? [String: Any] ?? [:]
        do {
            return ["jsonrpc": "2.0", "id": id, "result": try await dispatch(method: method, params: params, scope: scope)]
        } catch let e as RPCError {
            return Self.errorResponse(id: id, code: e.code, message: e.message)
        } catch {
            return Self.errorResponse(id: id, code: -32603, message: error.localizedDescription)
        }
    }

    func dispatch(method: String, params: [String: Any], scope: ToolScope? = nil) async throws -> [String: Any] {
        switch method {
        case "initialize":
            let requested = params["protocolVersion"] as? String ?? ""
            if let name = Self.nonEmpty((params["clientInfo"] as? [String: Any])?["name"]) { await onClient(String(name.prefix(40))) }
            return [
                "protocolVersion": Self.protocolVersions.contains(requested) ? requested : Self.protocolVersions[0],
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "w1dget", "title": "W1dget", "version": Self.version],
                "instructions": DesignGuide.instructions,
            ]
        case "ping":
            return [:]
        case "tools/list":
            return ["tools": Self.tools]
        case "tools/call":
            guard let name = params["name"] as? String else { throw RPCError(code: -32602, message: "Missing tool name") }
            guard Self.toolNames.contains(name) else {
                throw RPCError(code: -32602, message: "Unknown tool: \(name)")
            }
            let args = params["arguments"] as? [String: Any] ?? [:]
            do {
                return try await callTool(name, args, scope: scope).json
            } catch {
                // Tool failures go back to the model as results it can act on.
                return ToolResult.text(error.localizedDescription, isError: true).json
            }
        default:
            throw RPCError(code: -32601, message: "Method not found: \(method)")
        }
    }

    static func errorResponse(id: Any, code: Int, message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    static func encode(_ obj: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes])) ?? Data("{}".utf8)
    }

    // MARK: - Tools

    struct ToolResult {
        var content: [[String: Any]]
        var isError = false

        static func text(_ s: String, isError: Bool = false) -> ToolResult {
            ToolResult(content: [["type": "text", "text": s]], isError: isError)
        }

        var json: [String: Any] { ["content": content, "isError": isError] }
    }

    struct ToolError: LocalizedError {
        var errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static let idProperty: [String: Any] = ["type": "string", "description": "Widget id from create_widget or list_widgets."]
    static let requestProperty: [String: Any] = [
        "type": "string",
        "description": "The user's request in their own words. Kept as the widget's history.",
    ]
    static let variantProperty: [String: Any] = [
        "type": "string",
        "description": "Variant id (from get_widget or save_variant) or its exact name.",
    ]
    static let familyProperty: [String: Any] = [
        "type": "string",
        "enum": WidgetFamilyKind.allCases.map(\.rawValue) + ["all"],
        "description": "Size to render. Default: all sizes the spec defines.",
    ]

    // Keep only names for dispatch. Building tool schemas is for discovery.
    private static let toolNames = Set(tools.compactMap { $0["name"] as? String })

    static var tools: [[String: Any]] {
        func tool(_ name: String, _ title: String, _ description: String, _ properties: [String: Any] = [:], required: [String] = [],
                  readOnly: Bool = false, destructive: Bool = false) -> [String: Any] {
            [
                "name": name,
                "title": title,
                "description": description,
                "inputSchema": ["type": "object", "properties": properties, "required": required],
                "annotations": ["readOnlyHint": readOnly, "destructiveHint": destructive],
            ]
        }
        let spec = SpecSchema.json
        let compact = SpecSchema.compact(spec)
        return [
            tool("get_design_guide", "Get design guide",
                 "Call once without arguments for the core. If needed, choose one follow-up skill or finished Gallery spec.",
                 ["topic": ["type": "string", "enum": DesignGuide.Topic.allCases.map(\.rawValue), "description": "Default core. examples lists Gallery ids."],
                  "example": ["type": "string", "description": "Return one Gallery spec by id, e.g. rain. Overrides topic."]],
                 readOnly: true),
            tool("list_widgets", "List widgets", "Lists the widgets saved in W1dget.", readOnly: true),
            tool("get_widget", "Get widget", "Returns a widget's full spec and request history.",
                 ["id": idProperty], required: ["id"], readOnly: true),
            tool("create_widget", "Create widget",
                 "Saves a new macOS desktop widget from a WidgetSpec, fetches its data sources, and reports any bindings that didn't resolve together with samples of the real API responses. If it reports problems, fix the spec and call update_widget.",
                 ["spec": spec, "request": requestProperty], required: ["spec"]),
            tool("update_widget", "Update widget",
                 "Replaces a widget's spec with a full updated spec, then validates its data like create_widget does. Desktop widgets showing it update automatically.",
                 ["id": idProperty, "spec": compact, "request": requestProperty], required: ["id", "spec"]),
            tool("preview_widget", "Preview widget",
                 "Renders a widget to PNG with live data, exactly as it appears on the desktop. Pass `id` for a saved widget, or `spec` to try an unsaved one. Use appearance 'both' for all sizes in light and dark in one call.",
                 ["id": idProperty, "spec": compact, "family": familyProperty,
                  "variant": ["type": "string", "description": "With `id`: render this variant (id or name) instead of the widget's default parameters."],
                  "appearance": ["type": "string", "enum": ["light", "dark", "both"], "description": "Light (default), dark or both at reduced scale."]],
                 readOnly: true),
            tool("sample_data_source", "Sample data source",
                 "Fetches a JSON API the way a widget data source would and returns a truncated sample of the response, so you can write correct binding paths.",
                 [
                     "url": ["type": "string", "description": "HTTPS URL of a JSON API. May contain {{secret:NAME}} placeholders."],
                     "command": ["type": "string", "description": "Instead of url: an approved shell command to run, as a command data source would."],
                     "method": ["type": "string", "enum": ["GET", "POST"]],
                     "headers": ["type": "object", "additionalProperties": ["type": "string"], "description": "Request headers; put API keys in as {{secret:NAME}}."],
                     "body": ["type": "string"],
                 ]),
            tool("list_secrets", "List secrets",
                 "Lists the API keys the user stored in W1dget (names and the hosts each may be sent to, never the values). Use one in a data source's url, headers or body as {{secret:NAME}}. If the API needs a key that isn't listed, ask the user to add it in W1dget → Settings → Keys; never put a key in the spec.",
                 readOnly: true),
            tool("delete_widget", "Delete widget", "Deletes a widget. Desktop widgets showing it go blank.",
                 ["id": idProperty], required: ["id"], destructive: true),
            tool("save_variant", "Save variant",
                 "Adds or changes a variant of a widget that declares `parameters`: a name plus values, e.g. name \"Kraków\" with {\"city\": \"Kraków\"}. Each variant appears in the desktop widget picker as \"<widget> · <variant>\" and keeps its own data. Then fetches the variant's data and reports problems like create_widget. Pass `variantId` to change an existing variant.",
                 ["id": idProperty,
                  "name": ["type": "string", "description": "Variant name shown after the widget's name, e.g. \"Kraków\"."],
                  "values": ["type": "object", "additionalProperties": true, "description": "Values by parameter id. Parameters left out use their defaults."],
                  "variantId": variantProperty],
                 required: ["id", "name"]),
            tool("delete_variant", "Delete variant", "Deletes a variant of a widget. Desktop widgets showing it go blank.",
                 ["id": idProperty, "variantId": variantProperty], required: ["id", "variantId"], destructive: true),
        ]
    }

    func callTool(_ name: String, _ args: [String: Any], scope: ToolScope? = nil) async throws -> ToolResult {
        try check(name, args, scope)
        switch name {
        case "get_design_guide":
            let raw = Self.nonEmpty(args["topic"]) ?? "core"
            guard let topic = DesignGuide.Topic(rawValue: raw) else {
                throw ToolError("Choose a topic: " + DesignGuide.Topic.allCases.map(\.rawValue).joined(separator: ", "))
            }
            return .text(try DesignGuide.read(topic, example: Self.nonEmpty(args["example"])))

        case "list_widgets":
            let mine = scope.map(widget(of:))
            let docs = store.list().filter { mine == nil || $0.id == mine! }
            guard !docs.isEmpty else { return .text("No widgets yet. Create one with create_widget.") }
            let rows: [[String: Any]] = docs.map {
                var row: [String: Any] = [
                    "id": $0.id.uuidString,
                    "name": $0.spec.name,
                    "summary": $0.spec.summary,
                    "sizes": $0.spec.supportedFamilies.map(\.rawValue),
                    "updatedAt": ISO8601DateFormatter().string(from: $0.updatedAt),
                ]
                if !$0.variants.isEmpty { row["variants"] = $0.variants.map { ["id": $0.id.uuidString, "name": $0.name] } }
                return row
            }
            return .text(Self.pretty(rows))

        case "get_widget":
            let doc = try loadDocument(args)
            let specObject = try JSONSerialization.jsonObject(with: JSONEncoder().encode(doc.spec))
            var result: [String: Any] = ["id": doc.id.uuidString, "requests": doc.prompts, "spec": specObject]
            if !doc.variants.isEmpty {
                result["variants"] = try doc.variants.map { variant in
                    ["id": variant.id.uuidString, "name": variant.name,
                     "values": try JSONSerialization.jsonObject(with: JSONEncoder().encode(doc.spec.parameterValues(variant.values)))]
                }
            }
            return .text(Self.pretty(result))

        case "create_widget":
            let spec = try Self.decodeSpec(args["spec"])
            var doc = WidgetDocument(prompts: [], spec: spec)
            if let request = Self.nonEmpty(args["request"]) { doc.prompts.append(request) }
            return try await saveAndValidate(doc, isNew: true, scope: scope)

        case "update_widget":
            var doc = try loadDocument(args)
            doc.spec = try Self.decodeSpec(args["spec"])
            if let request = Self.nonEmpty(args["request"]) { doc.prompts.append(request) }
            return try await saveAndValidate(doc, isNew: false, scope: scope)

        case "preview_widget":
            let spec: WidgetSpec
            var cached: DataContext?
            var instance: WidgetInstance?
            if args["spec"] != nil {
                spec = try Self.decodeSpec(args["spec"])
            } else {
                let doc = try loadDocument(args)
                let variant = try Self.nonEmpty(args["variant"]).map { try findVariant($0, in: doc) }
                instance = WidgetInstance(document: doc, variant: variant)
                spec = doc.spec
                cached = store.loadCache(instance!.id)
            }
            let families: [WidgetFamilyKind]
            switch args["family"] as? String ?? "all" {
            case "all": families = spec.supportedFamilies
            case let raw:
                guard let f = WidgetFamilyKind(rawValue: raw) else { throw ToolError("Unknown family '\(raw)'.") }
                families = [f]
            }
            guard !families.isEmpty else { throw ToolError("The spec has no layouts to render.") }
            let appearance = args["appearance"] as? String ?? "light"
            guard ["light", "dark", "both"].contains(appearance) else { throw ToolError("Use light, dark or both for appearance.") }
            // An unsaved widget's scripts get a store of their own, gone after the preview.
            let scratch = SpecStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("w1dget-preview-\(UUID().uuidString)"))
            defer { try? FileManager.default.removeItem(at: scratch.root) }
            let resolver = instance.map { self.resolver.owned(by: $0.document.id, in: store) } ?? self.resolver.owned(by: UUID(), in: scratch)
            var resolved = await resolver.resolve(spec, storedState: instance.map { store.loadState($0.id) },
                                                  parameters: instance?.parameterValues)
                .merged(withFallback: cached)
            if let instance {
                resolved = store.context(resolved, for: instance)
            }
            let rendered = await resolver.render(spec, context: resolved)
            let ctx = rendered.context
            var request = Drawing.Request(spec: rendered.spec, context: ctx, families: families, dark: appearance == "dark")
            request.both = appearance == "both" && spec.appearance == .auto
            let drawn = try await drawing.draw(request)
            var content: [[String: Any]] = []
            for family in families {
                func appendImage(_ png: Data, _ mode: String) {
                    content.append(["type": "text", "text": "\(family.displayName) (\(family.rawValue)), \(mode):"])
                    content.append(["type": "image", "data": png.base64EncodedString(), "mimeType": "image/png"])
                }
                let key = family.rawValue
                if request.both, let light = drawn.images[key + "-light"], let dark = drawn.images[key + "-dark"] {
                    if light == dark {
                        appendImage(light, "light and dark (identical)")
                    } else {
                        appendImage(light, "light")
                        appendImage(dark, "dark")
                    }
                } else if !request.both, let png = drawn.images[key] {
                    appendImage(png, spec.appearance == .auto ? appearance : "locked \(spec.appearance.rawValue)")
                } else {
                    throw ToolError("Rendering the \(key) size failed.")
                }
            }
            content.append(["type": "text", "text": Self.dataReport(spec: rendered.spec, context: ctx, layoutProblems: drawn.overflows, advice: drawn.advice)])
            if let note = await statusNote() { content.append(["type": "text", "text": "⚠️ \(note)"]) }
            return ToolResult(content: content)

        case "sample_data_source":
            let url = Self.nonEmpty(args["url"]) ?? ""
            let command = Self.nonEmpty(args["command"]) ?? ""
            guard url.isEmpty != command.isEmpty else { throw ToolError("Pass exactly one of `url` or `command`.") }
            let headers = (args["headers"] as? [String: String] ?? [:]).sorted { $0.key < $1.key }
                .map { DataSource.Header(name: $0.key, value: $0.value) }
            let source = DataSource(id: "sample", url: url, method: args["method"] as? String ?? "GET",
                                    headers: headers, body: args["body"] as? String ?? "", command: command)
            let creds = source.literalCredentials
            if !creds.isEmpty { throw ToolError(Self.literalCredentialMessage(creds)) }
            let ctx = await resolver.resolve(WidgetSpec(name: "sample", dataSources: [source], layouts: []))
            if let error = ctx.errors["sample"] { throw ToolError("Request failed: \(error)") }
            guard let value = ctx.values["sample"] else { throw ToolError("No response.") }
            return .text("Response (arrays truncated to their first 3 items):\n\(value.sample(limit: 8000))")

        case "list_secrets":
            guard secrets.isAvailable else { throw ToolError(SecretError.unavailable.localizedDescription) }
            let list = try secrets.list()
            guard !list.isEmpty else {
                return .text("No secrets yet. If an API needs a key, ask the user to add it in W1dget → Settings → Keys (a name such as OPENWEATHER_KEY, the key, and the API's host), then use {{secret:NAME}}.")
            }
            return .text(Self.pretty(list.map { ["name": $0.name, "placeholder": "{{secret:\($0.name)}}", "hosts": $0.hosts] }))

        case "save_variant":
            var doc = try loadDocument(args)
            guard !doc.spec.parameters.isEmpty else {
                throw ToolError("\"\(doc.spec.name)\" declares no `parameters`. Add them to the spec with update_widget first, e.g. {\"id\": \"city\", \"title\": \"City\", \"type\": \"text\", \"default\": \"London\"}, and read them as {{param.city}}.")
            }
            guard let name = Self.nonEmpty(args["name"]) else { throw ToolError("`name` is required.") }
            let values = try Self.variantValues(args["values"], for: doc.spec)
            var variant: WidgetVariant
            if let ref = Self.nonEmpty(args["variantId"]) {
                variant = try findVariant(ref, in: doc)
                variant.name = name
                variant.values = values
            } else {
                variant = WidgetVariant(name: name, values: values)
            }
            if doc.variants.contains(where: { $0.id != variant.id && $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                throw ToolError("\"\(doc.spec.name)\" already has a variant named \"\(name)\". Pass its `variantId` to change it, or pick another name.")
            }
            if let index = doc.variants.firstIndex(where: { $0.id == variant.id }) {
                doc.variants[index] = variant
            } else {
                doc.variants.append(variant)
            }
            try commit(doc, isNew: false, scope: scope)
            let instance = WidgetInstance(document: doc, variant: variant)
            // New values mean different data: drop what was fetched for the old ones.
            store.removeCachedData(for: variant.id)
            let fetched = await resolver.owned(by: doc.id, in: store).resolve(doc.spec, storedState: store.loadState(variant.id), parameters: instance.parameterValues)
            // Undone, stopped or changed while fetching: this data belongs to values that are gone.
            guard store.load(doc.id)?.variants.first(where: { $0.id == variant.id })?.values == variant.values else { throw JobError.changedMeanwhile }
            store.saveCache(fetched, for: variant.id)
            let rendered = await resolver.render(doc.spec, context: store.context(fetched, for: instance))
            await onChange(doc.id)
            let note = await statusNote().map { "\n\n⚠️ \($0)" } ?? ""
            let shown = Self.pretty(try JSONSerialization.jsonObject(with: JSONEncoder().encode(instance.parameterValues)))
            return .text("""
            Saved variant "\(variant.name)" of "\(doc.spec.name)" (variant id: \(variant.id.uuidString)). On the desktop, \
            pick "\(instance.displayName)" in the widget's Edit menu.

            Values: \(shown)

            \(Self.dataReport(spec: rendered.spec, context: rendered.context, id: doc.id))\(note)
            """)

        case "delete_variant":
            var doc = try loadDocument(args)
            guard let ref = Self.nonEmpty(args["variantId"]) else { throw ToolError("`variantId` is required.") }
            let variant = try findVariant(ref, in: doc)
            doc.variants.removeAll { $0.id == variant.id }
            try store.save(doc)
            store.deleteInstanceData(variant.id)
            await onChange(doc.id)
            return .text("Deleted variant \"\(variant.name)\" of \"\(doc.spec.name)\".")

        case "delete_widget":
            let doc = try loadDocument(args)
            store.delete(doc.id)
            await onChange(nil)
            return .text("Deleted \"\(doc.spec.name)\".")

        default:
            throw ToolError("Unknown tool \(name).")
        }
    }

    // MARK: - Helpers

    /// The one widget a scoped run may touch: the one it changes, or the one it made.
    private func widget(of scope: ToolScope) -> UUID? { scope.widget ?? store.job(scope.job)?.widget }

    /// Keeps a run started inside the app to the widget it was asked for. Its request, or a widget
    /// that came from someone else, may try to talk it into more.
    private func check(_ name: String, _ args: [String: Any], _ scope: ToolScope?) throws {
        guard let scope else { return }
        guard LocalAgent.tools.contains(name) else { throw ToolError("\(name) isn't available here.") }
        guard store.job(scope.job)?.isEnded == false else { throw JobError.ended }
        let mine = widget(of: scope)
        switch name {
        case "create_widget":
            if let mine { throw JobError.alreadyMade(mine) }
        case "get_widget", "update_widget", "save_variant", "preview_widget":
            if name == "preview_widget", args["spec"] != nil { return }
            guard let mine, UUID(uuidString: Self.nonEmpty(args["id"]) ?? "") == mine else {
                throw ToolError(mine.map { "Only widget \($0.uuidString) can be used here." } ?? "Make the widget with create_widget first.")
            }
        case "sample_data_source":
            guard let command = Self.nonEmpty(args["command"]) else { return }
            // An allowed command's output belongs to the widget it was allowed for.
            let own = mine.flatMap { store.load($0) }?.spec.dataSources.contains { $0.command == command } ?? false
            guard own else { throw ToolError("Commands can't be tried here. Put it in the widget; the user is asked to allow it.") }
        default: break
        }
    }

    private func commit(_ doc: WidgetDocument, isNew: Bool, scope: ToolScope?) throws {
        if let scope { try store.save(doc, forJob: scope.job, isNew: isNew) } else { try store.save(doc) }
    }

    func saveAndValidate(_ doc: WidgetDocument, isNew: Bool, scope: ToolScope? = nil) async throws -> ToolResult {
        var doc = doc
        if let problem = Self.structuralProblem(doc.spec) { throw ToolError("Invalid spec: \(problem)") }
        let fetched = await resolver.owned(by: doc.id, in: store).resolve(doc.spec, storedState: store.loadState(doc.id))
        // Fetching took a while; the person may have deleted the widget or added sets of options.
        if !isNew {
            guard let current = store.load(doc.id) else { throw JobError.deleted }
            doc.variants = current.variants
        }
        try commit(doc, isNew: isNew, scope: scope)
        store.saveCache(fetched, for: doc.id)
        let rendered = await resolver.render(doc.spec, context: fetched)
        let ctx = rendered.context
        await onChange(doc.id)
        let sizes = doc.spec.supportedFamilies.map(\.rawValue).joined(separator: ", ")
        let note = await statusNote().map { "\n\n⚠️ \($0)" } ?? ""
        // The widget is saved by now, so a drawing problem is something to report, not an error.
        var checks = Drawing.Result()
        do { checks = try await drawing.draw(.init(spec: rendered.spec, context: ctx)) } catch { checks.overflows = [error.localizedDescription] }
        return .text("""
        \(isNew ? "Created" : "Updated") widget "\(doc.spec.name)" (id: \(doc.id.uuidString)). Sizes: \(sizes).

        \(Self.dataReport(spec: rendered.spec, context: ctx, id: doc.id, layoutProblems: checks.overflows, advice: checks.advice))\(note)
        """)
    }

    static func dataReport(spec: WidgetSpec, context: DataContext, id: UUID? = nil, layoutProblems: [String] = [], advice: [String] = []) -> String {
        let diag = SpecDiagnostics(spec: spec, context: context)
        let next = id.map { "then call update_widget with id \($0.uuidString)" } ?? "then try again"
        let layout = layoutProblems.isEmpty ? "" : """


        Layout doesn't fit:
        \(layoutProblems.map { "- \($0)" }.joined(separator: "\n"))
        Adjust the sizes so everything fits, \(next).
        """
        let tips = advice.isEmpty ? "" : "\n\nDesign advice (optional):\n" + advice.map { "- \($0)" }.joined(separator: "\n")
        if diag.isClean {
            return (spec.dataSources.isEmpty
                ? "✓ Structure is valid (no data sources)."
                : "✓ All \(spec.dataSources.count) data source(s) loaded and every binding resolves.") + layout + tips
        }
        let samples = context.values.filter { $0.key != ScriptEngine.errorKey }.sorted { $0.key < $1.key }.map { id, value in
            "<response source=\"\(id)\">\n\(value.sample())\n</response>"
        }.joined(separator: "\n")
        return """
        Problems found:
        \(diag.report)

        Actual responses (arrays truncated to their first 3 items):
        \(samples.isEmpty ? "(no successful responses)" : samples)

        Fix the binding paths (and the script, if it reported problems) so they match the real \
        response shapes; in a script, data arrives as `data.<sourceId>`. If a source failed because a \
        secret is missing or not allowed for that host, tell the user what to add in W1dget → \
        Settings → Keys instead of changing the spec. If it failed otherwise, switch to a different \
        API that serves the same data. Send the full corrected spec, \(next).\(layout)\(tips)
        """
    }

    static func structuralProblem(_ spec: WidgetSpec) -> String? {
        if spec.name.trimmingCharacters(in: .whitespaces).isEmpty { return "`name` is empty." }
        if spec.layouts.isEmpty && !spec.hasScript { return "`layouts` is empty; provide at least small and medium, or a `script`." }
        let ids = spec.dataSources.map(\.id)
        if ids.contains(DataContext.stateKey) { return "the data source id 'state' is reserved for the widget's state." }
        if ids.contains(DataContext.parameterKey) { return "the data source id 'param' is reserved for the widget's parameters." }
        let paramIDs = spec.parameters.map(\.id)
        if Set(paramIDs).count != paramIDs.count { return "parameter ids must be unique." }
        if let problem = spec.parameters.lazy.compactMap(\.problem).first { return problem + "." }
        if Set(ids).count != ids.count { return "data source ids must be unique." }
        for source in spec.dataSources {
            let creds = source.literalCredentials
            if !creds.isEmpty { return "data source '\(source.id)': \(literalCredentialMessage(creds))" }
            let kinds = [!source.url.trimmingCharacters(in: .whitespaces).isEmpty, source.isCommand, source.isScript].filter { $0 }.count
            if kinds != 1 { return "data source '\(source.id)' needs exactly one of `url`, `command` or `script`." }
        }
        return nil
    }

    /// Specs are saved with every version, so keys must never be written into them.
    static func literalCredentialMessage(_ found: [String]) -> String {
        "it contains an API key in plain text (\(found.joined(separator: ", "))). Keys are kept out of specs: call list_secrets and use {{secret:NAME}} instead; if the key isn't stored yet, ask the user to add it in W1dget → Settings → Keys."
    }

    func loadDocument(_ args: [String: Any]) throws -> WidgetDocument {
        guard let raw = Self.nonEmpty(args["id"]) else { throw ToolError("`id` is required.") }
        guard let id = UUID(uuidString: raw), let doc = store.load(id) else {
            throw ToolError("No widget with id \(raw). Call list_widgets to see the ids.")
        }
        return doc
    }

    /// A variant of `doc` by id or exact (case-insensitive) name.
    func findVariant(_ ref: String, in doc: WidgetDocument) throws -> WidgetVariant {
        if let id = UUID(uuidString: ref), let v = doc.variants.first(where: { $0.id == id }) { return v }
        if let v = doc.variants.first(where: { $0.name.caseInsensitiveCompare(ref) == .orderedSame }) { return v }
        let known = doc.variants.map { "\"\($0.name)\" (\($0.id.uuidString))" }.joined(separator: ", ")
        throw ToolError("\"\(doc.spec.name)\" has no variant \"\(ref)\". " + (known.isEmpty ? "It has no variants yet." : "Its variants: \(known)."))
    }

    /// Checks a `save_variant` `values` object against the spec's parameters.
    static func variantValues(_ value: Any?, for spec: WidgetSpec) throws -> [String: JSONValue] {
        guard let value, !(value is NSNull) else { return [:] }
        let object: [String: Any]
        switch value {
        case let o as [String: Any]: object = o
        case let s as String:
            guard let o = (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] else {
                throw ToolError("`values` must be an object of parameter values.")
            }
            object = o
        default: throw ToolError("`values` must be an object of parameter values.")
        }
        var out: [String: JSONValue] = [:]
        let params = Dictionary(uniqueKeysWithValues: spec.parameters.map { ($0.id, $0) })
        for (key, raw) in object {
            guard let param = params[key] else {
                throw ToolError("\"\(spec.name)\" has no parameter '\(key)'. Its parameters: \(spec.parameters.map(\.id).joined(separator: ", ")).")
            }
            let json = JSONValue(any: raw)
            if param.type == .choice, !param.options.contains(json.plainText) {
                throw ToolError("'\(key)' must be one of: \(param.options.joined(separator: ", ")).")
            }
            if param.type == .number, json.doubleValue == nil,
               Double(json.plainText.trimmingCharacters(in: .whitespaces)) == nil {
                throw ToolError("'\(key)' must be a number.")
            }
            out[key] = param.coerce(json)
            if param.type == .number, let number = out[key]?.doubleValue, !param.allows(number) {
                throw ToolError("'\(key)' must be \([param.min.map { "at least \($0.formatted())" }, param.max.map { "at most \($0.formatted())" }].compactMap { $0 }.joined(separator: " and ")).")
            }
        }
        return out
    }

    /// Decodes a spec passed as a JSON object, or as a JSON string (some clients stringify nested objects).
    static func decodeSpec(_ value: Any?) throws -> WidgetSpec {
        let data: Data
        switch value {
        case let s as String: data = Data(s.utf8)
        case let obj? where JSONSerialization.isValidJSONObject(obj): data = try JSONSerialization.data(withJSONObject: obj)
        default: throw ToolError("`spec` is required and must be a WidgetSpec object.")
        }
        do {
            return try JSONDecoder().decode(WidgetSpec.self, from: data)
        } catch let DecodingError.keyNotFound(key, ctx) {
            throw ToolError("Invalid spec: missing '\(key.stringValue)' at \(path(ctx.codingPath)).")
        } catch let DecodingError.typeMismatch(_, ctx), let DecodingError.valueNotFound(_, ctx) {
            throw ToolError("Invalid spec at \(path(ctx.codingPath)): \(ctx.debugDescription)")
        } catch let DecodingError.dataCorrupted(ctx) {
            throw ToolError("Invalid spec at \(path(ctx.codingPath)): \(ctx.debugDescription)")
        }
    }

    /// A spec typed by hand, held to the same rules as one from an AI client.
    public static func validatedSpec(json: String) throws -> WidgetSpec {
        let spec = try decodeSpec(json)
        if let problem = structuralProblem(spec) { throw ToolError("Invalid spec: \(problem)") }
        return spec
    }

    static func path(_ keys: [CodingKey]) -> String {
        keys.isEmpty ? "the top level" : keys.map { $0.intValue.map { "[\($0)]" } ?? ".\($0.stringValue)" }.joined()
    }

    static func nonEmpty(_ value: Any?) -> String? {
        guard let s = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s
    }

    static func pretty(_ obj: Any) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}

/// Limits a client to one job: making one widget, or changing the given one. The app puts it in
/// the address it hands to the agent it starts (`/mcp?job=<id>&widget=<id>`).
public struct ToolScope: Hashable, Sendable {
    public var job: UUID
    public var widget: UUID?

    public init(job: UUID, widget: UUID?) { self.job = job; self.widget = widget }

    init?(path: String) {
        let items = URLComponents(string: path)?.queryItems ?? []
        guard let job = items.first(where: { $0.name == "job" }) else { return nil }
        // An id that can't be read must not open up everything else.
        self.init(job: UUID(uuidString: job.value ?? "") ?? UUID(), widget: items.first { $0.name == "widget" }.map { UUID(uuidString: $0.value ?? "") ?? UUID() })
    }

    public func address(_ endpoint: String) -> String {
        "\(endpoint)?job=\(job.uuidString)" + (widget.map { "&widget=\($0.uuidString)" } ?? "")
    }
}
