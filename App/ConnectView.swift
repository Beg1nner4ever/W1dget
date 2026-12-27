import AppKit
import SwiftUI
import W1dgetKit

/// An app that can use W1dget, and what happens when the user presses connect.
struct AgentSetup: Identifiable {
    enum Method {
        /// Runs in the user's shell.
        case command(String)
        /// Opens the app, which asks the user to add W1dget.
        case link(URL)
        /// Adds W1dget to Claude Desktop's settings file.
        case claudeDesktop(String)
        /// Nothing to automate: the address to paste into the app's own settings.
        case address(String)
    }

    let id: String
    let name: String
    let blurb: String
    let method: Method

    static func all(endpoint: String) -> [AgentSetup] {
        var out = [
            AgentSetup(id: "claude", name: "Claude Code", blurb: "Ask for widgets from any Claude Code chat.",
                       method: .command("claude mcp add --scope user --transport http w1dget \(endpoint)")),
            AgentSetup(id: "codex", name: "Codex", blurb: "Ask for widgets from any Codex chat.", method: .command("codex mcp add w1dget --url \(endpoint)")),
            AgentSetup(id: "desktop", name: "Claude", blurb: "The Claude app for Mac. Restart it afterwards.",
                       method: .claudeDesktop(Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/w1dget-mcp").path)),
        ]
        let config = Data(#"{"url":"\#(endpoint)"}"#.utf8).base64EncodedString()
        if let encoded = config.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
           let url = URL(string: "cursor://anysphere.cursor-deeplink/mcp/install?name=w1dget&config=\(encoded)") {
            out.append(AgentSetup(id: "cursor", name: "Cursor", blurb: "Cursor opens and asks you to confirm.", method: .link(url)))
        }
        if let encoded = #"{"name":"w1dget","type":"http","url":"\#(endpoint)"}"#.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
           let url = URL(string: "vscode:mcp/install?\(encoded)") {
            out.append(AgentSetup(id: "vscode", name: "VS Code", blurb: "VS Code opens and asks you to confirm.", method: .link(url)))
        }
        out.append(AgentSetup(id: "other", name: "Another app", blurb: "Copy W1dget's address and paste it where that app adds connectors.", method: .address(endpoint)))
        return out
    }
}

struct ConnectView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @DeveloperMode private var developer
    @State private var results: [String: (ok: Bool, text: String)] = [:]
    @State private var working: String?
    @State private var notFound = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 16) {
                Pocket(results.values.contains { $0.ok } ? .happy : .calm, width: 54)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.maker.agents.isEmpty ? "Get a helper for your widgets" : "Connect an app").font(Theme.title)
                    Text(intro).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if model.maker.agents.isEmpty {
                VStack(spacing: 0) {
                    install(.claude, "https://claude.com/product/claude-code")
                    Divider()
                    install(.codex, "https://openai.com/codex/")
                }
                .background(Theme.field, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line) }
                HStack {
                    Text("Ask from another app").font(Theme.section).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("I installed one. Check again") { Task { await model.maker.locateAgents(); notFound = model.maker.agents.isEmpty } }.buttonStyle(.plainLink)
                }
                if notFound { Text("W1dget still can't find one. Open it once and sign in, then check again.").foregroundStyle(Theme.warning) }
            }
            VStack(spacing: 0) {
                ForEach(AgentSetup.all(endpoint: model.endpoint)) { agent in
                    if agent.id != "claude" { Divider() }
                    row(agent)
                }
            }
            .background(Theme.field, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line) }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.soft(.main)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 560)
        .background(Theme.canvas)
        .foregroundStyle(Theme.text)
        .font(Theme.body)
        .onDisappear { Task { await model.maker.locateAgents() } }
    }

    private var intro: String {
        model.maker.agents.isEmpty
            ? "W1dget has Claude Code or Codex make the widgets you ask for. Install one and sign in. The gallery works without them."
            : "You can already make widgets here with \(model.maker.agents.map(\.name).formatted(.list(type: .or))). Connect the apps you'd also like to ask from."
    }

    private func install(_ agent: LocalAgent, _ address: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(agent.name).font(Theme.group)
                Text(agent == .claude ? "By Anthropic. Needs a Claude account." : "By OpenAI. Needs a ChatGPT account.").font(Theme.small).foregroundStyle(Theme.secondary)
            }
            Spacer()
            Link("Get \(agent.name)", destination: URL(string: address)!).buttonStyle(.soft(.main))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func row(_ agent: AgentSetup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(agent.name).font(Theme.group)
                    Text(lastUsed(agent) ?? agent.blurb).font(Theme.small).foregroundStyle(Theme.secondary)
                }
                Spacer()
                if working == agent.id {
                    ProgressView().controlSize(.small)
                } else {
                    Button(label(agent)) { connect(agent) }.buttonStyle(.soft).disabled(working != nil)
                        .accessibilityLabel("\(label(agent)) \(agent.name)")
                }
            }
            if let result = results[agent.id] {
                Label(result.text, systemImage: result.ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(result.ok ? Theme.accent : Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if developer {
                switch agent.method {
                case .command(let text), .address(let text): CodeBlock(text: text)
                case .claudeDesktop(let path): CodeBlock(text: #"{ "mcpServers": { "w1dget": { "command": "\#(path)", "args": ["mcp"] } } }"#)
                case .link: EmptyView()
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func label(_ agent: AgentSetup) -> String {
        if case .address = agent.method { return "Copy address" }
        return "Connect"
    }

    /// When it last talked to W1dget. Says nothing about now: widgets made in this app count too.
    private func lastUsed(_ agent: AgentSetup) -> String? {
        (model.service.status?.clients ?? [:]).filter { AgentName.friendly($0.key) == agent.name }.values.max()
            .map { "Last used \($0.formatted(.relative(presentation: .named)))." }
    }

    private func connect(_ agent: AgentSetup) {
        switch agent.method {
        case .command(let command): run(command, agent)
        case .link(let url):
            results[agent.id] = NSWorkspace.shared.open(url) ? (true, "Finish in \(agent.name).") : (false, "\(agent.name) isn't installed on this Mac.")
        case .claudeDesktop(let bridge):
            do {
                try ClaudeDesktop.connect(bridge: bridge)
                results[agent.id] = (true, "Connected. Quit and reopen Claude, then ask for a widget.")
            } catch { results[agent.id] = (false, error.localizedDescription) }
        case .address(let text):
            copyToPasteboard(text)
            results[agent.id] = (true, "Copied. Paste it where that app adds connectors or tools.")
        }
    }

    private func run(_ command: String, _ agent: AgentSetup) {
        working = agent.id
        Task {
            let outcome = await CommandRunner(timeout: 30).run(command)
            working = nil
            switch outcome {
            case .success: results[agent.id] = (true, "Connected. Start a new \(agent.name) chat and ask for a widget.")
            case .failure(let error):
                let text = error.localizedDescription
                results[agent.id] = if text.contains("already exists") {
                    (true, "\(agent.name) already has W1dget.")
                } else if text.contains("command not found") {
                    (false, "\(agent.name) isn't installed on this Mac.")
                } else {
                    (false, developer ? text : "\(agent.name) didn't accept the connection. Open it once, then try again.")
                }
            }
        }
    }
}

/// Claude Desktop has no command to add a server, so this edits its settings file, leaving
/// everything else in it alone.
enum ClaudeDesktop {
    struct Failure: LocalizedError { var errorDescription: String? }

    static func connect(bridge: String,
                        folder: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude")) throws {
        guard FileManager.default.fileExists(atPath: folder.path) else {
            throw Failure(errorDescription: "Claude isn't installed on this Mac, or was never opened.")
        }
        let file = folder.appendingPathComponent("claude_desktop_config.json")
        var root: [String: Any] = [:]
        if let data = try? Data(contentsOf: file), !data.isEmpty {
            guard let current = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw Failure(errorDescription: "Claude's settings file has an error in it, so W1dget left it alone.")
            }
            root = current
        }
        var servers = root["mcpServers"] as? [String: Any] ?? [:]
        servers["w1dget"] = ["command": bridge, "args": ["mcp"]]
        root["mcpServers"] = servers
        // The file may hold other servers' keys, so it keeps its permissions, or gets private ones.
        let mode = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.posixPermissions] ?? 0o600
        try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes]).write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
    }
}
