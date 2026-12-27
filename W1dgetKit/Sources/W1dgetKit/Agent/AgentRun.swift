import Foundation

/// A coding agent already on this Mac that can make a widget when asked from inside the app. It
/// runs without a window, on the user's own account, and gets W1dget's tools and nothing else.
public enum LocalAgent: String, Codable, CaseIterable, Sendable, Identifiable {
    case claude, codex

    public var id: String { rawValue }
    public var name: String { self == .claude ? "Claude Code" : "Codex" }
    public var executable: String { rawValue }

    /// Everything needed to design a widget. Deleting stays with the user.
    static let tools = ["get_design_guide", "list_widgets", "get_widget", "create_widget", "update_widget",
                        "preview_widget", "sample_data_source", "list_secrets", "save_variant"]

    /// Codex features that would hand the run more than W1dget's tools.
    static let codexExtras = ["apps", "plugins", "remote_plugin", "browser_use", "browser_use_external", "in_app_browser",
                              "computer_use", "image_generation", "memories", "shell_tool", "multi_agent", "hooks",
                              "tool_suggest", "goals", "skill_mcp_dependency_install"]

    /// Arguments for one unattended run that reads its prompt from standard input.
    public func arguments(endpoint: String) -> [String] {
        switch self {
        case .claude:
            ["-p", "--output-format", "stream-json", "--verbose", "--no-session-persistence",
             "--effort", "medium", "--tools", "", "--no-chrome", "--disable-slash-commands", "--setting-sources", "",
             "--strict-mcp-config", "--mcp-config", #"{"mcpServers":{"w1dget":{"type":"http","url":"\#(endpoint)"}}}"#,
             "--allowedTools", Self.tools.map { "mcp__w1dget__\($0)" }.joined(separator: ",")]
        case .codex:
            ["exec", "--json", "--ephemeral", "--ignore-user-config", "--ignore-rules", "--skip-git-repo-check", "--sandbox", "read-only"]
                + Self.codexExtras.flatMap { ["--disable", $0] }
                + ["-c", #"approval_policy="never""#,
                   "-c", #"mcp_servers.w1dget.url="\#(endpoint)""#,
                   "-c", "mcp_servers.w1dget.enabled_tools=[\(Self.tools.map { "\"\($0)\"" }.joined(separator: ","))]",
                   "-c", #"mcp_servers.w1dget.default_tools_approval_mode="approve""#,
                   "-"]
        }
    }

    /// Where the agent is installed. Apps opened from Finder don't get the shell's PATH, so look
    /// in the usual places too.
    public func locate(path: String? = CommandRunner.userPath, home: String = NSHomeDirectory()) -> URL? {
        let folders = (path ?? "").split(separator: ":").map(String.init)
            + ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.bun/bin", "\(home)/.npm-global/bin"]
        return folders.lazy.map { URL(fileURLWithPath: $0).appendingPathComponent(executable) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    public static func prompt(request: String, changing id: UUID?) -> String {
        let task = if let id {
            "Change the existing widget with id \(id.uuidString): read it with get_widget, then save it with update_widget. Keep everything the request doesn't mention."
        } else {
            "Make exactly one new widget with create_widget."
        }
        return """
        You work inside W1dget, a Mac app. A person typed the request below into it. \(task)

        Use only the w1dget tools. Call get_design_guide first. Fix every problem the tools report, then look \
        at the result with preview_widget. Somebody is waiting: design it well the first time, save it, and do at \
        most two rounds of polish. Give what the person may want to change (a city, a goal) friendly `parameters`.

        Nobody can answer questions: when something is missing, choose a sensible default. If the request can't be \
        a widget at all, make nothing and say why.

        Finish with one or two short sentences to the person: what the widget shows and anything they have to do. \
        They don't write code, so leave out ids, tools, specs and file names. Don't explain how to put it on the \
        desktop: the app shows a button for that.

        <request>
        \(request)
        </request>
        """
    }
}

/// What happened in a run, from the one-JSON-object-per-line output both agents print.
public enum AgentEvent: Hashable, Sendable {
    /// It called one of W1dget's tools, by the tool's plain name.
    case tool(String)
    /// A widget was saved.
    case saved(UUID)
    /// Its latest words to the user.
    case message(String)
    case failed(String)

    public static func parse(_ line: String) -> [AgentEvent] {
        guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let type = object["type"] as? String else { return [] }
        switch type {
        // Claude Code
        case "assistant":
            return blocks(object).compactMap { block in
                if block["type"] as? String == "tool_use", let name = block["name"] as? String {
                    return .tool(name.replacingOccurrences(of: "mcp__w1dget__", with: ""))
                }
                if block["type"] as? String == "text", let text = block["text"] as? String { return .message(text) }
                return nil
            }
        case "user":
            return blocks(object).filter { $0["is_error"] as? Bool != true }.flatMap { saved(in: $0["content"]) }
        case "result":
            let text = object["result"] as? String ?? ""
            if object["is_error"] as? Bool == true { return [.failed(text.isEmpty ? "The agent stopped early." : text)] }
            return text.isEmpty ? [] : [.message(text)]
        // Codex
        case "item.started", "item.completed":
            guard let item = object["item"] as? [String: Any] else { return [] }
            switch item["type"] as? String {
            case "mcp_tool_call":
                if type == "item.started" { return (item["tool"] as? String).map { [.tool($0)] } ?? [] }
                return saved(in: (item["result"] as? [String: Any])?["content"])
            case "agent_message" where type == "item.completed":
                return (item["text"] as? String).map { [.message($0)] } ?? []
            default: return []
            }
        case "turn.failed":
            return [.failed((object["error"] as? [String: Any])?["message"] as? String ?? "The agent stopped early.")]
        case "error":
            return [.failed(object["message"] as? String ?? "The agent stopped early.")]
        default: return []
        }
    }

    private static func blocks(_ object: [String: Any]) -> [[String: Any]] {
        (object["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
    }

    /// Finds `Created widget "…" (id: …)` in a tool's reply.
    private static func saved(in content: Any?) -> [AgentEvent] {
        let texts = (content as? [[String: Any]])?.compactMap { $0["text"] as? String } ?? (content as? String).map { [$0] } ?? []
        return texts.compactMap { text in
            guard text.hasPrefix("Created widget") || text.hasPrefix("Updated widget"),
                  let range = text.range(of: #"(?<=\(id: )[0-9A-Fa-f-]{36}(?=\))"#, options: .regularExpression) else { return nil }
            return UUID(uuidString: String(text[range])).map(AgentEvent.saved)
        }
    }
}
