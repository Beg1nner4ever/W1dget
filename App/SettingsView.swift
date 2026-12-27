import SwiftUI
import W1dgetKit

struct SettingsView: View {
    let updates: Updates

    var body: some View {
        TabView {
            GeneralSettingsView(updates: updates).tabItem { Label("General", systemImage: "gearshape") }
            AgentSettingsView().tabItem { Label("Agents", systemImage: "person.2") }
            PermissionsSettingsView().frame(height: 420).tabItem { Label("Permissions", systemImage: "hand.raised") }
            SecretsSettingsView().frame(height: 420).tabItem { Label("Keys", systemImage: "key") }
            NotificationsSettingsView().frame(height: 520).tabItem { Label("Notifications", systemImage: "bell") }
        }
        .frame(width: 540)
    }
}

struct GeneralSettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(AppLook.key) private var look = AppLook.system
    @DeveloperMode private var developer
    let updates: Updates
    @State private var checksForUpdates = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 18) {
                    ForEach(AppLook.allCases) { LookChoice(look: $0, selection: $look) }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .onChange(of: look) { look.apply() }
            } header: { Text("Appearance") } footer: {
                Text("For this app. Each widget has its own look, which you change on the widget.").foregroundStyle(.secondary)
            }
            Section {
                Toggle(isOn: Binding(get: { model.service.isOn }, set: { $0 ? model.service.turnOn() : model.service.turnOff() })) {
                    Text("Keep widgets fresh in the background")
                    Text(status)
                }
                if model.service.state == .needsApproval {
                    Button("Open Login Items…") { model.service.openLoginItems() }
                }
                if model.service.isOn, developer {
                    LabeledContent("Background service") { Button("Restart") { model.service.restart() } }
                }
            }
            if updates.isAvailable {
                Section {
                    Toggle("Check for updates automatically", isOn: $checksForUpdates)
                        .onChange(of: checksForUpdates) { updates.checksAutomatically = $1 }
                    LabeledContent("Version \(updates.version)") { Button("Check now") { updates.check() } }
                }
            }
            Section {
                Toggle(isOn: $developer) {
                    Text("Developer mode")
                    Text("Shows each widget's code and data, and the addresses and commands behind the buttons.")
                }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { checksForUpdates = updates.checksAutomatically; model.service.refresh() }
    }

    private var status: String {
        switch model.service.state {
        case .running: "On, also when this window is closed."
        case .starting: "Starting…"
        case .off: "Off. Widgets that read your Mac stop updating and agents can't connect."
        case .needsApproval: "macOS is waiting for you to allow W1dget in Login Items."
        case .failed(let why): why
        }
    }
}

/// A small window in the look it stands for.
private struct LookChoice: View {
    let look: AppLook
    @Binding var selection: AppLook

    var body: some View {
        let selected = selection == look
        Button { selection = look } label: {
            VStack(spacing: 8) {
                ZStack {
                    if look == .system {
                        window(dark: false)
                        window(dark: true).mask(alignment: .trailing) { Rectangle().frame(width: 52) }
                    } else {
                        window(dark: look == .dark)
                    }
                }
                .frame(width: 104, height: 68)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.primary.opacity(0.15)) }
                .padding(3)
                .overlay { if selected { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.accent, lineWidth: 3) } }
                Text(look.title).fontWeight(selected ? .semibold : .regular)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func window(dark: Bool) -> some View {
        ZStack {
            Color(white: dark ? 0.13 : 0.96)
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 4).fill(Theme.composerSwatch(dark: dark)).frame(height: 16)
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 5).fill(Theme.butter).frame(width: 22)
                    RoundedRectangle(cornerRadius: 5).fill(Color(white: dark ? 0.3 : 0.82))
                }
                .frame(height: 22)
            }
            .padding(11)
        }
    }
}

struct AgentSettingsView: View {
    @Environment(AppModel.self) private var model
    @DeveloperMode private var developer
    @State private var port = ""
    @State private var askAgain = false

    private var newPort: Int? {
        Int(port).flatMap { (1024...65535).contains($0) && $0 != model.settings.mcpPort ? $0 : nil }
    }

    var body: some View {
        @Bindable var maker = model.maker
        Form {
            Section {
                if maker.agents.isEmpty {
                    Text("No agent found on this Mac.").foregroundStyle(.secondary)
                } else {
                    Picker("Make widgets with", selection: Binding(get: { maker.agent ?? .claude }, set: { maker.preferred = $0 })) {
                        ForEach(maker.agents) { Text($0.name).tag($0) }
                    }
                }
                if maker.agents.contains(where: model.hasAgreed) || askAgain {
                    LabeledContent("Requests are sent without asking") {
                        Button("Ask me again") { LocalAgent.allCases.forEach { UserDefaults.standard.removeObject(forKey: AppModel.agreement($0)) }; askAgain = true }
                            .disabled(askAgain)
                    }
                }
            } footer: {
                Text("When you ask for a widget here, W1dget uses your own agent and plan. It can only work on that one widget, not on your files.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle(isOn: Binding(get: { model.settings.mcpEnabled }, set: { on in model.updateSettings { $0.mcpEnabled = on } })) {
                    Text("Let agents make widgets")
                    Text("Only apps on this Mac can connect.")
                }
                if developer {
                    LabeledContent("Address") { Text(model.endpoint).textSelection(.enabled) }
                    LabeledContent("Port") {
                        HStack {
                            TextField("Port", text: $port).labelsHidden().multilineTextAlignment(.trailing).frame(width: 80)
                            Button("Change") { if let newPort { model.updateSettings { $0.mcpPort = newPort } } }.disabled(newPort == nil)
                        }
                    }
                }
            } footer: {
                if developer { Text("After changing the port, connect your agents again.").foregroundStyle(.secondary) }
            }
            let clients = (model.service.status?.clients ?? [:]).sorted { $0.value > $1.value }.prefix(6)
            if !clients.isEmpty {
                Section("Recently connected") {
                    ForEach(clients, id: \.key) { client in
                        LabeledContent(AgentName.friendly(client.key)) { Text(client.value.formatted(.relative(presentation: .named))) }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { port = String(model.settings.mcpPort); model.service.refresh() }
        .task { await model.maker.locateAgents() }
    }
}

/// Every command the user has allowed, and the way to take it back.
struct PermissionsSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var opened: String?

    var body: some View {
        let permissions = model.permissions
        Form {
            Section {
                if permissions.isEmpty {
                    Text("Nothing is allowed. When a widget wants to run a command on your Mac, W1dget shows it to you first.").foregroundStyle(.secondary)
                }
                ForEach(permissions) { permission in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(permission.widgets.isEmpty ? "Not used by any widget" : permission.widgets.formatted(.list(type: .and)))
                                if permission.command == nil { Text("Allowed in an older version of W1dget.").font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            if permission.command != nil {
                                Button(opened == permission.id ? "Hide command" : "Show command") { opened = opened == permission.id ? nil : permission.id }.buttonStyle(.plainLink)
                            }
                            Button("Stop allowing") { model.revoke(permission) }
                                .accessibilityLabel("Stop allowing the command of \(permission.widgets.formatted(.list(type: .and)))")
                        }
                        if opened == permission.id, let command = permission.command { CodeBlock(text: CommandApprovals.readable(command)) }
                    }
                }
            } header: { Text("Commands that may run on your Mac") } footer: {
                if !permissions.isEmpty { Text("They run with your own permissions, also while W1dget is closed.").foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
    }
}

/// The names agents give themselves, as people know them.
enum AgentName {
    static func friendly(_ raw: String) -> String {
        let name = raw.lowercased()
        let known = [("claude-code", "Claude Code"), ("claude-ai", "Claude"), ("codex", "Codex"), ("cursor", "Cursor"),
                     ("visual studio code", "VS Code"), ("vscode", "VS Code"), ("windsurf", "Windsurf"), ("t3", "T3 Code")]
        return known.first { name.contains($0.0) }?.1 ?? raw
    }
}
