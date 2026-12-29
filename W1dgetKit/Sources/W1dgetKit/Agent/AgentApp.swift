import Foundation

/// A connection in the app's user-wide settings. No process or network access
/// during discovery. In particular, never run a login shell to find the PATH.
public struct AgentApp: Identifiable, Sendable {
    public enum State: Equatable, Sendable { case missing, found, connected, outdated }
    public let id, name: String
    public let website: URL
    public let bundleIDs: [String]
    public var maker: LocalAgent? { LocalAgent(rawValue: id) }

    private let file: String
    private let executable: String?
    private let format: Format
    private let applications: [String]

    private enum Format: Sendable {
        case json(section: String = "mcpServers", url: String = "url", type: String? = nil, comments: Bool = false)
        case bridge, toml, goose
    }

    private init(_ id: String, _ name: String, _ website: String, _ file: String, _ format: Format,
                 cli: String? = nil, bundle: String? = nil, apps: [String] = []) {
        self.id = id
        self.name = name
        self.website = URL(string: website)!
        self.file = file
        self.format = format
        self.executable = cli
        self.bundleIDs = bundle.map { [$0] } ?? []
        self.applications = apps
    }

    public static let all: [AgentApp] = [
        .init("claude", "Claude Code", "https://claude.com/product/claude-code", ".claude.json", .json(type: "http"), cli: "claude"),
        .init("desktop", "Claude", "https://claude.ai/download", "Library/Application Support/Claude/claude_desktop_config.json",
              .bridge, bundle: "com.anthropic.claudefordesktop", apps: ["Claude"]),
        .init("codex", "Codex", "https://openai.com/codex/", ".codex/config.toml", .toml,
              cli: "codex", bundle: "com.openai.codex", apps: ["Codex"]),
        .init("cursor", "Cursor", "https://cursor.com/", ".cursor/mcp.json", .json(comments: true),
              cli: "cursor", bundle: "com.todesktop.230313mzl4w4u92", apps: ["Cursor"]),
        .init("vscode", "VS Code", "https://code.visualstudio.com/", "Library/Application Support/Code/User/mcp.json",
              .json(section: "servers", type: "http", comments: true), cli: "code", bundle: "com.microsoft.VSCode", apps: ["Visual Studio Code"]),
        .init("gemini", "Gemini CLI", "https://geminicli.com/", ".gemini/settings.json", .json(url: "httpUrl", comments: true), cli: "gemini"),
        .init("grok", "Grok Build", "https://grok.com/build", ".grok/config.toml", .toml, cli: "grok"),
        .init("opencode", "OpenCode", "https://opencode.ai/", ".config/opencode/opencode.json",
              .json(section: "mcp", type: "remote", comments: true), cli: "opencode", bundle: "ai.opencode.desktop", apps: ["OpenCode"]),
        .init("copilot", "GitHub Copilot CLI", "https://github.com/features/copilot/cli/", ".copilot/mcp-config.json",
              .json(type: "http"), cli: "copilot"),
        .init("windsurf", "Windsurf", "https://windsurf.com/", ".config/devin/mcp_config.json",
              .json(url: "serverUrl"), cli: "windsurf", bundle: "com.exafunction.windsurf", apps: ["Windsurf"]),
        .init("zed", "Zed", "https://zed.dev/", ".config/zed/settings.json",
              .json(section: "context_servers", comments: true), cli: "zed", bundle: "dev.zed.Zed", apps: ["Zed"]),
        .init("antigravity", "Antigravity", "https://antigravity.google/", ".gemini/config/mcp_config.json",
              .json(url: "serverUrl"), cli: "agy", bundle: "com.google.antigravity", apps: ["Antigravity", "Google Antigravity"]),
        .init("kiro", "Kiro", "https://kiro.dev/", ".kiro/settings/mcp.json", .json(),
              cli: "kiro-cli", bundle: "dev.kiro.desktop", apps: ["Kiro"]),
        .init("lmstudio", "LM Studio", "https://lmstudio.ai/", ".lmstudio/mcp.json", .json(),
              cli: "lms", bundle: "com.lmstudio.app", apps: ["LM Studio"]),
        .init("goose", "Goose", "https://goose-docs.ai/", ".config/goose/config.yaml", .goose,
              cli: "goose", bundle: "com.block.goose", apps: ["Goose", "goose"])
    ]

    func settings(home: URL) -> URL {
        let url = home.appendingPathComponent(file)
        if id == "opencode", FileManager.default.fileExists(atPath: url.path + "c") {
            return URL(fileURLWithPath: url.path + "c")
        }
        return url
    }

    /// Its command line tool, found by looking only. Starting a shell to ask would run the user's
    /// startup files each time W1dget opens.
    func tool(home: URL, path: String?) -> URL? {
        guard let executable else { return nil }
        var directories = (path ?? "").split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
        directories += [".local/bin", ".bun/bin", ".npm-global/bin", ".grok/bin", ".opencode/bin", ".volta/bin", ".asdf/shims",
                        ".local/share/mise/shims", "Library/pnpm", ".claude/local"].map { home.appendingPathComponent($0).path }
        // nvm keeps the tools of each Node version apart; newest first.
        let nvm = home.appendingPathComponent(".nvm/versions/node")
        directories += ((try? FileManager.default.contentsOfDirectory(atPath: nvm.path)) ?? [])
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending }.map { nvm.appendingPathComponent($0 + "/bin").path }
        if home == FileManager.default.homeDirectoryForCurrentUser {
            directories += ["/opt/homebrew/bin", "/usr/local/bin"]
        }
        if id == "codex" { directories += apps(home: home).map { $0.appendingPathComponent("Contents/Resources").path } }
        return directories.lazy.map { URL(fileURLWithPath: $0).appendingPathComponent(executable) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private func apps(home: URL) -> [URL] {
        var roots = [home.appendingPathComponent("Applications")]
        if home == FileManager.default.homeDirectoryForCurrentUser { roots.append(URL(fileURLWithPath: "/Applications")) }
        return roots.flatMap { root in applications.map { root.appendingPathComponent($0 + ".app") } }
    }

    /// Whether the app itself is here, not only settings left by it.
    public func isInstalled(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                            path: String? = ProcessInfo.processInfo.environment["PATH"]) -> Bool {
        tool(home: home, path: path) != nil || apps(home: home).contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    public func state(endpoint: String, bridge: String, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                      path: String? = ProcessInfo.processInfo.environment["PATH"]) -> State {
        let url = settings(home: home)
        if FileManager.default.fileExists(atPath: url.path) {
            guard let data = try? SettingsFile.read(url) else { return .found }
            do {
                switch format {
                case .toml, .goose:
                    let block = try block(data)
                    guard let address = block.address else { return .found }
                    return address == endpoint && block.enabled && !block.isLimited ? .connected : .outdated
                default:
                    let root = try AgentJSON(data, comments: allowsComments)
                    guard let current = try root.child(section)?.child("w1dget")?.object else { return .found }
                    return matches(current, endpoint: endpoint, bridge: bridge) ? .connected : .outdated
                }
            } catch { return .found }
        }
        if isInstalled(home: home, path: path) { return .found }
        // Some GUI apps create their own settings directory before the MCP file.
        if !["claude", "gemini", "antigravity", "windsurf"].contains(id),
           FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path) { return .found }
        return .missing
    }

    public func connect(endpoint: String, bridge: String, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                        path: String? = ProcessInfo.processInfo.environment["PATH"]) async throws -> String {
        try edit(endpoint: endpoint, bridge: bridge, home: home, path: path, remove: false)
        guard state(endpoint: endpoint, bridge: bridge, home: home, path: path) == .connected else { throw SetupError.limited }
        return applications.isEmpty ? "Start a new \(name) chat and ask for a widget." : "Quit and reopen \(name), then ask for a widget."
    }

    public func disconnect(endpoint: String, bridge: String, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                           path: String? = ProcessInfo.processInfo.environment["PATH"]) async throws {
        try edit(endpoint: endpoint, bridge: bridge, home: home, path: path, remove: true)
    }

    private func block(_ data: Data) throws -> any ServerBlock { id == "goose" ? try YAMLBlock(data) : try TOMLBlock(data) }

    private var allowsComments: Bool {
        if case .json(_, _, _, let comments) = format { return comments }
        return false
    }

    private var section: String {
        if case .json(let key, _, _, _) = format { return key }
        return "mcpServers"
    }

    private func entry(endpoint: String, bridge: String) throws -> [String: Any] {
        if case .json(_, let key, let type, _) = format {
            var value: [String: Any] = [key: endpoint]
            value["type"] = type
            if id == "copilot" { value["tools"] = ["*"] }
            return value
        }
        guard let port = URL(string: endpoint)?.port, FileManager.default.isExecutableFile(atPath: bridge) else { throw SetupError.bridge }
        return ["command": bridge, "args": port == 47631 ? ["mcp"] : ["mcp", "--port", String(port)]]
    }

    private func matches(_ value: [String: Any], endpoint: String, bridge: String) -> Bool {
        guard value["disabled"] as? Bool != true, value["enabled"] as? Bool != false,
              let expected = try? entry(endpoint: endpoint, bridge: bridge) else { return false }
        return expected.allSatisfy { field, required in
            if field == "tools", let tools = value[field] as? [String] { return !Set(tools).isDisjoint(with: ["*", "create_widget"]) }
            return (required as? NSObject)?.isEqual(value[field]) == true
        }
    }

    private func edit(endpoint: String, bridge: String, home: URL, path: String?, remove: Bool) throws {
        let url = settings(home: home)
        do {
            guard let address = URLComponents(string: endpoint), address.scheme == "http", address.host == "127.0.0.1",
                  let port = address.port, (1...65535).contains(port), endpoint == "http://127.0.0.1:\(port)/mcp" else { throw SetupError.address }
            let old = try SettingsFile.read(url)
            if old == nil && remove { return }
            if old == nil && state(endpoint: endpoint, bridge: bridge, home: home, path: path) == .missing {
                throw SetupError.missing
            }
            let new: Data
            switch format {
            case .toml, .goose:
                let block = try block(old ?? Data())
                if remove && block.address == nil { return }
                if !remove && block.address == endpoint && block.enabled && id != "goose" { return }
                new = try block.updating(remove ? nil : endpoint)
            default:
                let root = try AgentJSON(old ?? Data("{}".utf8), comments: allowsComments)
                let servers = try root.child(section) ?? AgentJSON(Data("{}".utf8))
                let current = try servers.child("w1dget")
                if let current {
                    if !remove && matches(current.object, endpoint: endpoint, bridge: bridge) { return }
                    if case .json(_, let key, _, _) = format {
                        guard let address = current.object[key] as? String, isLocal(address),
                              current.object["command"] == nil else { throw SetupError.conflict }
                    } else {
                        guard let command = current.object["command"] as? String,
                              command.hasSuffix("/w1dget-mcp") || command == bridge && !command.isEmpty else { throw SetupError.conflict }
                    }
                } else if remove { return }
                var value: Data?
                if !remove {
                    var fields = try entry(endpoint: endpoint, bridge: bridge)
                    if let current {
                        // A repair must not discard headers, tool restrictions or comments.
                        if current.object["disabled"] as? Bool == true { fields["disabled"] = false }
                        if current.object["enabled"] as? Bool == false { fields["enabled"] = true }
                        if current.object["tools"] != nil { fields["tools"] = nil }
                        var result = current
                        for key in fields.keys.sorted() {
                            let data = try JSONSerialization.data(withJSONObject: fields[key]!, options: [.fragmentsAllowed, .withoutEscapingSlashes])
                            result = try AgentJSON(result.setting(key, to: data), comments: allowsComments)
                        }
                        value = result.data
                    } else {
                        value = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])
                    }
                }
                new = root.setting(section, to: servers.setting("w1dget", to: value))
                _ = try AgentJSON(new, comments: allowsComments)
            }
            // Goose's entry was just confirmed by a real parser, also when nothing had to change.
            if new == old { return }
            try SettingsFile.save(new, to: url, replacing: old)
        } catch let error as SetupError { throw error }
        catch { throw SetupError.write }
    }
}

enum SetupError: LocalizedError {
    case missing, invalid, write, changed, conflict, address, bridge, validation, limited
    var errorDescription: String? {
        switch self {
        case .missing: "W1dget couldn’t find the app. Open it once, then try again."
        case .invalid: "The app’s settings have an error or use an unfamiliar format. W1dget left them alone."
        case .write: "W1dget couldn’t safely change the settings. Check that you can edit them, then try again."
        case .changed: "The settings changed while W1dget was working. Please try again."
        case .conflict: "A different connection already uses the name w1dget. Rename it in the other app first."
        case .address: "Restart W1dget and try connecting again."
        case .bridge: "W1dget’s connector is missing. Reinstall W1dget and try again."
        case .limited: "W1dget is in the app’s settings, but they don’t let it use W1dget’s tools. Allow them in the app."
        case .validation: "W1dget couldn’t check the settings safely. Update the app and try again."
        }
    }
}
