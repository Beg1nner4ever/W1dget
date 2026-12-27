import AppKit
import SwiftUI
import W1dgetKit

/// An AI client and how to connect it.
struct AgentSetup: Identifiable {
    enum Method {
        /// Runs in the user's shell when they press connect.
        case command(String)
        /// Opens the client, which asks the user to add the server.
        case link(URL)
        /// Nothing to automate: the text to paste, and where.
        case paste(String, hint: String)
    }

    let id: String
    let name: String
    let method: Method

    static func all(endpoint: String) -> [AgentSetup] {
        let bridge = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/w1dget-mcp").path
        let desktop = """
        { "mcpServers": { "w1dget": { "command": "\(bridge)", "args": ["mcp"] } } }
        """
        var out = [
            AgentSetup(id: "claude", name: "Claude Code", method: .command("claude mcp add --scope user --transport http w1dget \(endpoint)")),
            AgentSetup(id: "codex", name: "Codex", method: .command("codex mcp add w1dget --url \(endpoint)")),
        ]
        let config = Data(#"{"url":"\#(endpoint)"}"#.utf8).base64EncodedString()
        if let encoded = config.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
           let url = URL(string: "cursor://anysphere.cursor-deeplink/mcp/install?name=w1dget&config=\(encoded)") {
            out.append(AgentSetup(id: "cursor", name: "Cursor", method: .link(url)))
        }
        if let encoded = #"{"name":"w1dget","type":"http","url":"\#(endpoint)"}"#.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
           let url = URL(string: "vscode:mcp/install?\(encoded)") {
            out.append(AgentSetup(id: "vscode", name: "VS Code", method: .link(url)))
        }
        out.append(AgentSetup(id: "desktop", name: "Claude Desktop", method: .paste(desktop, hint: "Claude > Settings > Developer > Edit Config, then restart Claude.")))
        out.append(AgentSetup(id: "other", name: "Anything else", method: .paste(endpoint, hint: "Add an MCP server of type HTTP with this address. T3 Code, Windsurf and most others take it.")))
        return out
    }
}

struct ConnectView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var picked = "claude"
    @State private var result: (ok: Bool, text: String)?
    @State private var working = false

    var body: some View {
        let agents = AgentSetup.all(endpoint: model.endpoint)
        let agent = agents.first { $0.id == picked } ?? agents[0]
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text("Connect an agent").font(Theme.font(20, .bold))
                Spacer()
                Button("done") { dismiss() }.buttonStyle(.bracket).keyboardShortcut(.cancelAction)
            }
            HStack(alignment: .top, spacing: 20) {
                VStack(spacing: 2) {
                    ForEach(agents) { row in
                        let selected = row.id == agent.id
                        Button { picked = row.id; result = nil } label: {
                            Text(row.name)
                                .font(Theme.font(12, selected ? .semibold : .regular))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(selected ? Theme.raised : .clear, in: RoundedRectangle(cornerRadius: Theme.small))
                                .overlay(alignment: .leading) { if selected { Theme.accent.frame(width: 3) } }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(working)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .frame(width: 160)
                Panel { setup(agent) }
            }
            Divider()
            seen
        }
        .padding(24)
        .frame(width: 680)
        .background(Theme.bg)
        .foregroundStyle(Theme.text)
        .font(Theme.font(12))
    }

    @ViewBuilder
    private func setup(_ agent: AgentSetup) -> some View {
        switch agent.method {
        case .command(let command):
            Text("W1dget runs this once to add itself to \(agent.name):").foregroundStyle(Theme.muted)
            CodeBlock(text: command)
            Button(working ? "connecting" : "connect \(agent.name)") { run(command, agent) }
                .buttonStyle(.bracket(.primary)).disabled(working)
        case .link(let url):
            Text("\(agent.name) opens and asks you to add W1dget.").foregroundStyle(Theme.muted)
            Button("connect \(agent.name)") {
                if NSWorkspace.shared.open(url) {
                    result = (true, "Confirm in \(agent.name) to finish.")
                } else {
                    result = (false, "\(agent.name) isn't installed on this Mac.")
                }
            }
            .buttonStyle(.bracket(.primary))
        case .paste(let text, let hint):
            Text(hint).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            CodeBlock(text: text)
        }
        if let result {
            Label(result.text, systemImage: result.ok ? "checkmark" : "exclamationmark.triangle.fill")
                .foregroundStyle(result.ok ? Theme.accentText : Theme.danger)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    private func run(_ command: String, _ agent: AgentSetup) {
        working = true
        result = nil
        Task {
            let outcome = await CommandRunner(timeout: 30).run(command)
            working = false
            switch outcome {
            case .success:
                result = (true, "Connected. Start a new \(agent.name) session and ask for a widget.")
            case .failure(let error):
                let text = error.localizedDescription
                if text.contains("already exists") {
                    result = (true, "\(agent.name) already has W1dget.")
                } else if text.contains("command not found") {
                    result = (false, "\(agent.name) isn't installed on this Mac.")
                } else {
                    result = (false, text)
                }
            }
        }
    }

    /// Proof that a connection works: who has actually talked to the service.
    @ViewBuilder
    private var seen: some View {
        let clients = (model.service.status?.clients ?? [:]).sorted { $0.value > $1.value }
        VStack(alignment: .leading, spacing: 8) {
            Kicker("agents seen")
            if clients.isEmpty {
                Text("None yet. An agent appears here the first time it connects.").foregroundStyle(Theme.muted)
            }
            ForEach(clients.prefix(5), id: \.key) { client in
                HStack {
                    Text(client.key).font(Theme.font(12, .medium))
                    Spacer()
                    Text(client.value.formatted(.relative(presentation: .named))).foregroundStyle(Theme.muted)
                }
            }
        }
    }
}
