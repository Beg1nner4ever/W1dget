import Foundation

public enum AgentKind: String, CaseIterable, Identifiable, Sendable {
    case claudeCode = "Claude Code"
    case codex = "Codex"
    case cursor = "Cursor"
    case manual = "Manual MCP"

    public var id: String { rawValue }
}

public struct AgentIntegration: Identifiable, Equatable, Sendable {
    public var id: AgentKind
    public var isDetected: Bool
    public var setupCommand: String
    public var configPath: String?

    public init(id: AgentKind, isDetected: Bool, setupCommand: String, configPath: String? = nil) {
        self.id = id
        self.isDetected = isDetected
        self.setupCommand = setupCommand
        self.configPath = configPath
    }
}

public enum AgentIntegrationCatalog {
    public static func defaults(port: Int = 47631) -> [AgentIntegration] {
        let endpoint = "http://127.0.0.1:\(port)/mcp"

        return [
            AgentIntegration(
                id: .claudeCode,
                isDetected: executableExists("claude"),
                setupCommand: "claude mcp add --transport http w1dget \(endpoint)"
            ),
            AgentIntegration(
                id: .codex,
                isDetected: executableExists("codex"),
                setupCommand: "codex mcp add w1dget --url \(endpoint)",
                configPath: "~/.codex/config.toml"
            ),
            AgentIntegration(
                id: .cursor,
                isDetected: cursorConfigExists(),
                setupCommand: "Add w1dget to ~/.cursor/mcp.json",
                configPath: "~/.cursor/mcp.json"
            ),
            AgentIntegration(
                id: .manual,
                isDetected: true,
                setupCommand: endpoint
            )
        ]
    }

    private static func executableExists(_ name: String) -> Bool {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        return path
            .split(separator: ":")
            .map(String.init)
            .contains { directory in
                FileManager.default.isExecutableFile(atPath: "\(directory)/\(name)")
            }
    }

    private static func cursorConfigExists() -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return FileManager.default.fileExists(atPath: home.appendingPathComponent(".cursor").path)
    }
}
