import Foundation
import Testing
@testable import W1dgetKit

private struct Home {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("w1dget-tests-\(UUID().uuidString)")
    var path: String { directory.appendingPathComponent("bin").path }
    var bridge: String { path + "/w1dget-mcp" }
    let endpoint = "http://127.0.0.1:47699/mcp"
    let previous = "http://127.0.0.1:47698/mcp"

    func put(_ path: String, _ contents: String, mode: Int = 0o640) throws {
        let file = directory.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
    }

    func read(_ path: String) throws -> String {
        try String(contentsOf: directory.appendingPathComponent(path), encoding: .utf8)
    }

    func state(_ app: AgentApp) -> AgentApp.State {
        app.state(endpoint: endpoint, bridge: bridge, home: directory, path: path)
    }

    @discardableResult
    func connect(_ app: AgentApp) async throws -> String {
        try await app.connect(endpoint: endpoint, bridge: bridge, home: directory, path: path)
    }

    func disconnect(_ app: AgentApp) async throws {
        try await app.disconnect(endpoint: endpoint, bridge: bridge, home: directory, path: path)
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }
}

struct AgentTests {
    private static let json = [
        ["claude", ".claude.json", "mcpServers", "url", "http"],
        ["desktop", "Library/Application Support/Claude/claude_desktop_config.json", "mcpServers", "command", ""],
        ["cursor", ".cursor/mcp.json", "mcpServers", "url", ""],
        ["vscode", "Library/Application Support/Code/User/mcp.json", "servers", "url", "http"],
        ["gemini", ".gemini/settings.json", "mcpServers", "httpUrl", ""],
        ["opencode", ".config/opencode/opencode.jsonc", "mcp", "url", "remote"],
        ["copilot", ".copilot/mcp-config.json", "mcpServers", "url", "http"],
        ["windsurf", ".config/devin/mcp_config.json", "mcpServers", "serverUrl", ""],
        ["zed", ".config/zed/settings.json", "context_servers", "url", ""],
        ["antigravity", ".gemini/config/mcp_config.json", "mcpServers", "serverUrl", ""],
        ["kiro", ".kiro/settings/mcp.json", "mcpServers", "url", ""],
        ["lmstudio", ".lmstudio/mcp.json", "mcpServers", "url", ""]
    ]

    @Test(arguments: json)
    func jsonConnections(_ row: [String]) async throws {
        let home = Home()
        defer { home.remove() }
        let app = try #require(AgentApp.all.first { $0.id == row[0] })
        let file = row[1]
        #expect(home.state(app) == .missing)
        try home.put("bin/w1dget-mcp", "#!/bin/sh\nexit 1\n", mode: 0o700)
        let comments = ["cursor", "vscode", "opencode", "zed", "gemini"].contains(app.id)
        let other = #""other" : { "env": {"TOKEN":"fixture-only"}, "args":["quote \" 🚲",3,true,null], "url":"https://example.org/#path" }"#
        let example = comments ? "/* other */\r\n   \(other), // keep this\r\n  " : other
        try home.put(file, "{\r\n  \"theme\" : \"café\", \"\(row[2])\": {\(example)}\r\n}\r\n")
        #expect(home.state(app) == .found)
        let note = try await home.connect(app)
        #expect(!note.contains("fixture-only"))
        #expect(home.state(app) == .connected)
        let first = try home.read(file)
        #expect(first.contains(example))
        let entry = try #require(AgentJSON(Data(first.utf8), comments: comments).child(row[2])?.child("w1dget")?.object)
        #expect(entry[row[3]] as? String == (app.id == "desktop" ? home.bridge : home.endpoint))
        if !row[4].isEmpty { #expect(entry["type"] as? String == row[4]) }
        if app.id == "desktop" { #expect(entry["args"] as? [String] == ["mcp", "--port", "47699"]) }
        if app.id == "copilot" { #expect(entry["tools"] as? [String] == ["*"]) }
        try await home.connect(app)
        #expect(try home.read(file) == first)
        let attributes = try FileManager.default.attributesOfItem(atPath: home.directory.appendingPathComponent(file).path)
        #expect(attributes[.posixPermissions] as? Int == 0o640)
        try home.put(file, first.replacingOccurrences(of: "47699", with: "47698"))
        #expect(home.state(app) == .outdated)
        try await home.connect(app)
        #expect(home.state(app) == .connected)
        if app.id == "desktop" {
            try FileManager.default.removeItem(atPath: home.bridge)
            #expect(home.state(app) == .outdated)
        }
        try await home.disconnect(app)
        #expect(home.state(app) == .found)
        let after = try home.read(file)
        #expect(after.contains(example))
        #expect(!after.contains("\"w1dget\""))
        try await home.disconnect(app)
        #expect(try home.read(file) == after)
        try home.put(file, "{\"private\":\"fixture-only\",")
        await #expect(throws: SetupError.self) { try await home.connect(app) }
        #expect(try home.read(file) == "{\"private\":\"fixture-only\",")
    }

    @Test func detectsAppAndExecutableWithoutLaunchingThem() async throws {
        let home = Home()
        defer { home.remove() }
        let claude = try #require(AgentApp.all.first { $0.id == "claude" })
        let cursor = try #require(AgentApp.all.first { $0.id == "cursor" })
        try home.put("bin/claude", "#!/bin/sh\n/usr/bin/touch \"\(home.directory.path)/unexpected\"\n", mode: 0o700)
        try home.put("Applications/Cursor.app/Contents/Info.plist", "")
        #expect(home.state(claude) == .found)
        #expect(home.state(cursor) == .found)
        try await home.connect(claude)
        let file = home.directory.appendingPathComponent(".claude.json")
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        #expect(home.state(claude) == .connected)
        #expect(Set(AgentApp.all.compactMap(\.maker)) == Set(LocalAgent.allCases))
    }

    @Test func refusesConflictsBrokenFilesAndLinks() async throws {
        let home = Home()
        defer { home.remove() }
        let app = try #require(AgentApp.all.first { $0.id == "vscode" })
        let url = app.settings(home: home.directory)
        let name = "Library/Application Support/Code/User/mcp.json"
        for text in [#"{"servers":{},"servers":{}}"#, #"{"servers":null}"#, #"{"servers": [1,}"#, #"{"servers":{"w1dget":{"url":"https://example.org/fixture-only"}}}"#, "{ /* broken"] {
            try home.put(name, text)
            do {
                try await home.connect(app)
                Issue.record("Accepted an invalid or conflicting file")
            } catch { #expect(!error.localizedDescription.contains("fixture-only")) }
            await #expect(throws: SetupError.self) { try await home.disconnect(app) }
            #expect(try home.read(name) == text)
        }
        try FileManager.default.removeItem(at: url)
        try home.put("target", "{}")
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: home.directory.appendingPathComponent("target"))
        await #expect(throws: SetupError.self) { try await home.connect(app) }
        #expect(try home.read("target") == "{}")
    }

    @Test(arguments: ["codex", "grok"])
    func toml(_ id: String) async throws {
        let home = Home()
        defer { home.remove() }
        let app = try #require(AgentApp.all.first { $0.id == id })
        let file = ".\(id)/config.toml"
        let before = "# keep\n[mcp_servers.other]\nurl = 'https://example.org'\nheaders = { x = 'fixture-only' }\n"
        let after = "[mcp_servers.w1dget2]\nurl = \"https://example.org\"\n"
        let ours = """
        [mcp_servers.w1dget]
        startup_timeout_sec = 10
        enabled_tools = ["create_widget", "preview_widget"]
        url = '\(home.previous)' # local
        enabled = false
        default_tools_approval_mode = "prompt"

        [mcp_servers.w1dget.tools.create_widget]
        approval_mode = "approve"
        """
        try home.put(file, before + ours + "\n" + after)
        #expect(home.state(app) == .outdated)
        try await home.connect(app)
        #expect(home.state(app) == .connected)
        let first = try home.read(file)
        #expect(first == before + ours.replacingOccurrences(of: home.previous, with: home.endpoint).replacingOccurrences(of: "false", with: "true") + "\n" + after)
        try await home.connect(app)
        #expect(try home.read(file) == first)
        try await home.disconnect(app)
        let removed = try home.read(file)
        #expect(removed.contains(before) && removed.contains(after))
        #expect(!removed.contains("approval_mode") && !removed.contains("[mcp_servers.w1dget]"))
        try await home.connect(app)
        #expect(home.state(app) == .connected)
        try home.put(file, before + "broken = [")
        await #expect(throws: SetupError.self) { try await home.connect(app) }
        #expect(try home.read(file) == before + "broken = [")
        try home.put(file, ours + "\nenabled_tools = [\n \"create_widget\",\n]\n")
        try await home.disconnect(app)
        #expect(try home.read(file) == "\n", "lists over several lines go too")
    }

    @Test func gooseYAML() async throws {
        let home = Home()
        defer { home.remove() }
        let app = try #require(AgentApp.all.first { $0.id == "goose" })
        let file = ".config/goose/config.yaml"
        let lines = "    other:\n      name: sample # keep\n      envs:\n        TOKEN: fixture-only\nother: true\n"
        try home.put(file, "extensions:\n" + lines)
        try await home.connect(app)
        let first = try home.read(file)
        #expect(home.state(app) == .connected)
        #expect(first.contains(lines))
        try await home.connect(app)
        #expect(try home.read(file) == first)
        try home.put(file, first.replacingOccurrences(of: home.endpoint, with: home.previous))
        #expect(home.state(app) == .outdated)
        try await home.connect(app)
        #expect(try home.read(file) == first)
        try await home.disconnect(app)
        #expect(try home.read(file) == "extensions:\n" + lines)
        for text in ["broken: [", "extensions:\n  x: 1\n  x: 2", "extensions: [1,2]"] {
            try home.put(file, text)
            await #expect(throws: SetupError.self) { try await home.connect(app) }
            #expect(try home.read(file) == text)
        }
    }

    /// A comment ending in the other kind of line ending once hid the next server, which then went too.
    @Test(arguments: ["codex", "goose"])
    func mixedLineEndings(_ id: String) async throws {
        let home = Home()
        defer { home.remove() }
        let app = try #require(AgentApp.all.first { $0.id == id })
        let (file, text) = id == "codex"
            ? (".codex/config.toml", "model = \"x\"\r\n[mcp_servers.w1dget]\r\nurl = \"\(home.endpoint)\" # ours\n[mcp_servers.other]\nurl = \"https://example.org\"\r\n")
            : (".config/goose/config.yaml", "extensions:\r\n  w1dget:\r\n    uri: \"\(home.endpoint)\" # ours\n  other:\n    uri: \"https://example.org\"\r\n")
        try home.put(file, text)
        if id == "codex" {
            try await home.disconnect(app)
            #expect(try home.read(file).utf8.elementsEqual("model = \"x\"\r\n[mcp_servers.other]\nurl = \"https://example.org\"\r\n".utf8))
        } else {
            await #expect(throws: SetupError.self) { try await home.disconnect(app) }
            await #expect(throws: SetupError.self) { try await home.connect(app) }
            #expect(try home.read(file).utf8.elementsEqual(text.utf8))
        }
    }

    @Test func aSaveInBetweenWins() throws {
        let home = Home()
        defer { home.remove() }
        try home.put("a.json", "old")
        let url = home.directory.appendingPathComponent("a.json")
        #expect(throws: SetupError.changed) {
            try SettingsFile.save(Data("ours".utf8), to: url, replacing: Data("old".utf8)) { if $0 == 0 { try? Data("theirs".utf8).write(to: url, options: .atomic) } }
        }
        #expect(try home.read("a.json") == "theirs")
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.directory.path) == ["a.json"])
        // What macOS keeps beside the contents stays.
        #expect(setxattr(url.path, "com.example.note", "hi", 2, 0, 0) == 0)
        try SettingsFile.save(Data("ours".utf8), to: url, replacing: Data("theirs".utf8))
        #expect(try home.read("a.json") == "ours" && getxattr(url.path, "com.example.note", nil, 0, 0, 0) == 2)
    }

    @Test func doesNotClaimAConnectionTheAppBlocks() async throws {
        let home = Home()
        defer { home.remove() }
        let app = try #require(AgentApp.all.first { $0.id == "copilot" })
        try home.put(".copilot/mcp-config.json", "{\"mcpServers\":{\"w1dget\":{\"type\":\"http\",\"url\":\"\(home.previous)\",\"tools\":[]}}}")
        await #expect(throws: SetupError.limited) { try await home.connect(app) }
        #expect(try home.read(".copilot/mcp-config.json").contains("\"tools\":[]"))
    }

    @Test func findsToolsWithoutAShell() throws {
        let home = Home()
        defer { home.remove() }
        try home.put(".nvm/versions/node/v9.1.0/bin/claude", "", mode: 0o700)
        try home.put(".nvm/versions/node/v22.0.0/bin/claude", "", mode: 0o700)
        #expect(LocalAgent.claude.locate(path: nil, home: home.directory.path)?.path.contains("v22.0.0") == true)
        #expect(home.state(try #require(AgentApp.all.first { $0.id == "claude" })) == .found)
    }

    @Test func aHugeSaveInBetweenWinsToo() throws {
        let home = Home()
        defer { home.remove() }
        try home.put("a.json", "old")
        let url = home.directory.appendingPathComponent("a.json"), huge = Data(count: 16_777_217)
        #expect(throws: SetupError.changed) {
            try SettingsFile.save(Data("ours".utf8), to: url, replacing: Data("old".utf8)) { if $0 == 0 { try? huge.write(to: url, options: .atomic) } }
        }
        #expect(try Data(contentsOf: url) == huge)
    }

    @Test func refusesYAMLReferences() async throws {
        let home = Home()
        defer { home.remove() }
        let app = try #require(AgentApp.all.first { $0.id == "goose" })
        let text = "extensions:\n  w1dget:\n    uri: \"\(home.endpoint)\"\n    timeout: &t 300\n  other:\n    timeout: *t\n"
        try home.put(".config/goose/config.yaml", text)
        await #expect(throws: SetupError.self) { try await home.disconnect(app) }
        #expect(try home.read(".config/goose/config.yaml") == text)
    }

    @Test(arguments: [("[]", false), ("[\n  \"get_widget\",\n]", false), ("[\"create_widget\"]", true), ("[\n  \"create_widget\", # yes\n  \"get_widget\"\n]", true)])
    func seesToolLimits(_ tools: String, _ works: Bool) throws {
        let home = Home()
        defer { home.remove() }
        try home.put(".codex/config.toml", "[mcp_servers.w1dget]\nurl = \"\(home.endpoint)\"\nenabled_tools = \(tools)\n")
        #expect(home.state(try #require(AgentApp.all.first { $0.id == "codex" })) == (works ? .connected : .outdated))
    }

    /// However often the app saves meanwhile, its latest file is the one that stays.
    @Test(arguments: 1...4) func theLatestSaveWins(_ times: Int) throws {
        let home = Home()
        defer { home.remove() }
        try home.put("a.json", "old")
        let url = home.directory.appendingPathComponent("a.json")
        #expect(throws: SetupError.changed) {
            try SettingsFile.save(Data("ours".utf8), to: url, replacing: Data("old".utf8)) { if $0 < times { try? Data("save \($0)".utf8).write(to: url, options: .atomic) } }
        }
        #expect(try home.read("a.json") == "save \(times - 1)")
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.directory.path) == ["a.json"])
    }

    @Test func leavesTextThatOnlyLooksLikeOurs() async throws {
        let home = Home()
        defer { home.remove() }
        let codex = try #require(AgentApp.all.first { $0.id == "codex" }), goose = try #require(AgentApp.all.first { $0.id == "goose" })
        let example = "[mcp_servers.w1dget]\nurl = \"\(home.previous)\"\n"
        for text in ["developer_instructions = \"\"\"\u{200D}\n\(example)# end\"\"\"\n", "notes = '''\n\(example)'''\n[a.\"b.c\"] # x\nlist = [ # ]\n \"]\",\n]\n",
                     "a = \"\"\"x\\\"\"\"\n\(example)\"\"\"\"\"\nb = 1"] {
            try home.put(".codex/config.toml", text)
            #expect(home.state(codex) == .found)
            try await home.disconnect(codex)
            #expect(try home.read(".codex/config.toml") == text)
            try await home.connect(codex)
            #expect(home.state(codex) == .connected)
            #expect(try home.read(".codex/config.toml").hasPrefix(text))
            try await home.disconnect(codex)
            #expect(try home.read(".codex/config.toml").trimmingCharacters(in: .newlines) == text.trimmingCharacters(in: .newlines))
        }
        for text in ["extensions:\n  w1dget:#backup:\n    uri: \"\(home.endpoint)\"\n",
                     "extensions:\n  other:\n    description: \"text\n  w1dget:\n    uri: \(home.endpoint)\n    end\"\n"] {
            try home.put(".config/goose/config.yaml", text)
            try? await home.disconnect(goose)
            #expect(try home.read(".config/goose/config.yaml") == text)
        }
    }

    @Test(arguments: ["?job=a&widget=b", "#x"])
    func keepsAnAddressWithLimits(_ extra: String) async throws {
        let home = Home()
        defer { home.remove() }
        for (id, file, text) in [("codex", ".codex/config.toml", "[mcp_servers.w1dget]\nurl = \"\(home.previous)\(extra)\"\n"),
                                 ("cursor", ".cursor/mcp.json", "{\"mcpServers\":{\"w1dget\":{\"url\":\"\(home.previous)\(extra)\"}}}"),
                                 ("goose", ".config/goose/config.yaml", "extensions:\n  w1dget:\n    uri: \"\(home.previous)\(extra)\"\n")] {
            let app = try #require(AgentApp.all.first { $0.id == id })
            try home.put(file, text)
            await #expect(throws: SetupError.conflict) { try await home.connect(app) }
            #expect(try home.read(file) == text)
        }
    }

    @Test(arguments: ["\"disabled_tools\" = [\"create_widget\"]", "\"enabled_tools\" = ['get_widget'] # \"create_widget\"", "enabled_tools = [\"xcreate_widget\"]"])
    func seesQuotedToolLimits(_ line: String) throws {
        let home = Home()
        defer { home.remove() }
        try home.put(".codex/config.toml", "[mcp_servers.w1dget]\nurl = \"\(home.endpoint)\"\n\(line)\n")
        #expect(home.state(try #require(AgentApp.all.first { $0.id == "codex" })) == .outdated)
    }

    @Test func refusesToWriteWhatItCouldNotReadBack() async throws {
        let home = Home()
        defer { home.remove() }
        let app = try #require(AgentApp.all.first { $0.id == "claude" })
        let text = "{\"x\":\"" + String(repeating: "a", count: 16_777_170) + "\"}"
        try home.put(".claude.json", text)
        await #expect(throws: SetupError.write) { try await home.connect(app) }
        #expect(try home.read(".claude.json") == text)
    }

    /// An app that opened the file before we replaced it writes into the old one.
    @Test func aWriteToTheOpenFileIsKept() throws {
        let home = Home()
        defer { home.remove() }
        try home.put("a.json", "old")
        let url = home.directory.appendingPathComponent("a.json"), open = try FileHandle(forWritingTo: url)
        #expect(throws: SetupError.changed) {
            try SettingsFile.save(Data("ours".utf8), to: url, replacing: Data("old".utf8)) {
                // Its own thread: the shared queue can be busy with other tests for longer than `save` waits.
                if $0 == 0 { Thread.detachNewThread { usleep(100_000); try? open.write(contentsOf: Data("their".utf8)); try? open.close() } }
            }
        }
        #expect(try home.read("a.json") == "their")
    }

    /// Settings left by a removed app must not get it connected by itself.
    @Test func leftoverSettingsAreNotAnInstalledApp() throws {
        let home = Home()
        defer { home.remove() }
        let app = try #require(AgentApp.all.first { $0.id == "gemini" })
        try home.put(".gemini/settings.json", "{}")
        #expect(home.state(app) == .found)
        #expect(!app.isInstalled(home: home.directory, path: home.path))
        try home.put("bin/gemini", "#!/bin/sh\n", mode: 0o755)
        #expect(app.isInstalled(home: home.directory, path: home.path))
    }

    @Test func gooseIsConnectedOnlyWhenItReallyIs() async throws {
        let home = Home()
        defer { home.remove() }
        let app = try #require(AgentApp.all.first { $0.id == "goose" }), file = ".config/goose/config.yaml"
        try home.put(file, "extensions:\n  w1dget:\n    \"enabled\": false\n    uri: \"\(home.endpoint)\"\n")
        #expect(home.state(app) == .outdated)
        try await home.connect(app)
        #expect(try home.read(file).contains("\"enabled\": true"))
        let text = "extensions:\n  other:\n    description: \"text\n  w1dget:\n    uri: \(home.endpoint)\n    end\"\n"
        try home.put(file, text)
        #expect(home.state(app) == .found)
        await #expect(throws: SetupError.self) { try await home.connect(app) }
        #expect(try home.read(file) == text)
    }
}
