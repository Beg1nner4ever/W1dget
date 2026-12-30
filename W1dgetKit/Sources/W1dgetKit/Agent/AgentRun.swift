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

    /// Where the agent is installed, found the same way as in the list of apps.
    public func locate(path: String? = ProcessInfo.processInfo.environment["PATH"], home: String = NSHomeDirectory()) -> URL? {
        AgentApp.all.first { $0.id == id }?.tool(home: URL(fileURLWithPath: home, isDirectory: true), path: path)
    }

    /// How a run says that it can't get at the data. `AgentEvent.needs` reads it.
    static let needsMarker = "CAN'T REACH:"

    /// The same request for an agent the user runs themselves, with their own connections and permissions.
    public static func handover(request: String, changing id: UUID?, needs: [String]) -> String {
        """
        Use the w1dget tools to \(id.map { "change my desktop widget with id \($0.uuidString)" } ?? "make me a desktop widget"). My request:

        \(request)

        \(needs.isEmpty ? "" : "W1dget couldn't reach this by itself: \(needs.joined(separator: ", ")). ")\
        Find the data on this Mac or through your other connections, and only read it. The widget loads its data by \
        itself later, without you, so give it a source that works on its own, such as a web address or a read-only \
        command. I approve commands in W1dget. If you can't find the data, ask me and don't make up numbers.
        """
    }

    /// A script for Terminal that opens this agent with a prompt. It removes itself first.
    public static func terminalScript(tool: URL, prompt: String) -> String {
        func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        return "#!/bin/zsh -l\nrm -f -- \"$0\"\ncd ~\nclear\nexec \(quoted(tool.path)) \(quoted(prompt))\n"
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

        Nobody can answer questions: when a detail is missing, choose a sensible default. If the request can't be \
        a widget at all, make nothing and say why.

        You can't see the person's other apps, files, accounts or connections. When the widget needs data from one \
        of those, or from a name you don't recognize, and neither a public address, a key from list_secrets nor a \
        standard macOS command gives you exactly that data, stop before saving anything. Never save a stand-in: no \
        form to fill in by hand, no other source, no sample numbers. Your last message is then only this line, with \
        the names as the person wrote them:
        \(needsMarker) name, name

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
    /// A widget may have been saved: time to read the job's record.
    case saved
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

    /// What a run couldn't reach, from its closing words; nil when it didn't say so.
    public static func needs(in reply: String) -> [String]? {
        let plain = reply.replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: "*", with: "")
        guard let line = plain.split(separator: "\n").first(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix(LocalAgent.needsMarker) }),
              let start = line.range(of: LocalAgent.needsMarker)?.upperBound else { return nil }
        let names = line[start...].split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " .\"'`")) }
        return names.filter { !$0.isEmpty }.prefix(4).map { String($0.prefix(40)) }
    }

    private static func blocks(_ object: [String: Any]) -> [[String: Any]] {
        (object["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
    }

    /// Whether a tool's reply says it saved something.
    private static func saved(in content: Any?) -> [AgentEvent] {
        let texts = (content as? [[String: Any]])?.compactMap { $0["text"] as? String } ?? (content as? String).map { [$0] } ?? []
        return texts.contains { text in ["Created widget", "Updated widget", "Saved variant"].contains(where: text.hasPrefix) } ? [.saved] : []
    }
}
