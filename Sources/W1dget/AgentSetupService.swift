import Foundation
import W1dgetCore

struct AgentSetupService {
    func configure(_ integration: AgentIntegration) throws -> String {
        switch integration.id {
        case .claudeCode, .codex:
            return try runShell(integration.setupCommand)
        case .cursor:
            return try configureCursor(endpoint: "http://127.0.0.1:47631/mcp")
        case .manual:
            return "Manual endpoint: \(integration.setupCommand)"
        }
    }

    private func runShell(_ command: String) throws -> String {
        let process = Process()
        let output = Pipe()
        let error = Pipe()

        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", command]
        process.standardOutput = output
        process.standardError = error

        try process.run()
        process.waitUntilExit()

        let stdout = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let stderr = String(data: error.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""

        guard process.terminationStatus == 0 else {
            throw SetupError.commandFailed(stderr.isEmpty ? stdout : stderr)
        }

        return stdout.isEmpty ? "Configured." : stdout
    }

    private func configureCursor(endpoint: String) throws -> String {
        let fileManager = FileManager.default
        let configDirectory = fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".cursor", isDirectory: true)
        let configURL = configDirectory.appendingPathComponent("mcp.json")
        try fileManager.createDirectory(at: configDirectory, withIntermediateDirectories: true)

        var root: [String: Any] = [:]
        if fileManager.fileExists(atPath: configURL.path) {
            let backupURL = configURL.deletingLastPathComponent().appendingPathComponent("mcp.json.\(Int(Date().timeIntervalSince1970)).bak")
            try fileManager.copyItem(at: configURL, to: backupURL)

            let data = try Data(contentsOf: configURL)
            root = (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        }

        var servers = root["mcpServers"] as? [String: Any] ?? [:]
        servers["w1dget"] = ["url": endpoint]
        root["mcpServers"] = servers

        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: configURL, options: [.atomic])
        return "Configured Cursor at \(configURL.path)"
    }
}

enum SetupError: Error, LocalizedError {
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .commandFailed(let message):
            message.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}
