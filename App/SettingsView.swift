import SwiftUI
import W1dgetKit

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, apps, permissions, keys, notifications

    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: "General"
        case .apps: "AI apps"
        case .permissions: "Permissions"
        case .keys: "Keys"
        case .notifications: "Notifications"
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .apps: "sparkles"
        case .permissions: "hand.raised"
        case .keys: "key"
        case .notifications: "bell"
        }
    }
}

/// Every page has the same size, so nothing jumps when you move between them.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    let updates: Updates

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(SettingsPage.allCases) { page in
                    let selected = page == model.settingsPage
                    Button { model.settingsPage = page } label: {
                        HStack(spacing: 9) {
                            Image(systemName: page.symbol).frame(width: 20).foregroundStyle(selected ? Theme.accent : Theme.secondary)
                            Text(page.title).fontWeight(selected ? .semibold : .regular)
                            Spacer(minLength: 0)
                            if page == .general, model.service.state == .needsApproval { Circle().fill(Theme.warning).frame(width: 7, height: 7).accessibilityLabel("Needs attention") }
                        }
                        .padding(.horizontal, 9).frame(height: 32)
                        .background(selected ? Theme.selection : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
                Spacer()
                HStack(spacing: 8) {
                    Pocket(width: 26)
                    Text("W1dget \(updates.version)").font(Theme.small).foregroundStyle(Theme.secondary)
                }
                .padding(.leading, 9)
            }
            .padding(12)
            .frame(width: 190)
            .background(Theme.sidebar)
            Divider()
            Group {
                switch model.settingsPage {
                case .general: GeneralSettingsView(updates: updates)
                case .apps: AppsSettingsView()
                case .permissions: PermissionsSettingsView()
                case .keys: SecretsSettingsView()
                case .notifications: NotificationsSettingsView()
                }
            }
            .scrollContentBackground(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.canvas)
        }
        .font(Theme.body)
        .foregroundStyle(Theme.text)
        .frame(width: 740, height: 560)
        .navigationTitle(model.settingsPage.title)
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
                    Text(status).foregroundStyle(Theme.secondary)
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
                    LabeledContent("You have version \(updates.version)") { Button("Check now") { updates.check() } }
                }
            }
            Section {
                Toggle(isOn: $developer) {
                    Text("Developer mode")
                    Text("Shows each widget's code and data, and the addresses and commands behind the buttons.").foregroundStyle(Theme.secondary)
                }
            }
            Section {
                LabeledContent("Help and ideas") {
                    HStack(spacing: 14) {
                        Button("Show the welcome again") { model.showsWelcome = true; NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.makeKeyAndOrderFront(nil) }
                        Link("Website", destination: URL(string: "https://beg1nner.com/apps/w1dget")!)
                        Link("Source code", destination: URL(string: "https://github.com/Beg1nner4ever/W1dget")!)
                    }
                    .buttonStyle(.plainLink)
                }
            } footer: { Text("W1dget is free and open source.").foregroundStyle(.secondary) }
        }
        .formStyle(.grouped)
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

/// Who can make widgets: the apps on this Mac, and which one does it when you ask in W1dget.
struct AppsSettingsView: View {
    @Environment(AppModel.self) private var model
    @DeveloperMode private var developer
    @State private var port = ""
    @State private var askAgain = false

    private var newPort: Int? {
        Int(port).flatMap { (1024...65535).contains($0) && $0 != model.settings.mcpPort ? $0 : nil }
    }

    var body: some View {
        let maker = model.maker
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Found on this Mac").font(Theme.group).accessibilityAddTraits(.isHeader)
                    AppsList(allowsDisconnecting: true)
                    MoreApps().padding(.top, 2)
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("When you ask in W1dget").font(Theme.group).accessibilityAddTraits(.isHeader)
                    VStack(spacing: 0) {
                        row("Make widgets with") {
                            if maker.agents.isEmpty { Text("Nothing yet").foregroundStyle(Theme.secondary) } else {
                                Picker("Make widgets with", selection: Binding(get: { maker.agent ?? .claude }, set: { maker.preferred = $0 })) {
                                    ForEach(maker.agents) { Text($0.name).tag($0) }
                                }
                                .labelsHidden().fixedSize()
                            }
                        }
                        if maker.agents.contains(where: model.hasAgreed) || askAgain {
                            Divider()
                            row("Requests are sent without asking") {
                                Button("Ask me again") { LocalAgent.allCases.forEach { UserDefaults.standard.removeObject(forKey: AppModel.agreement($0)) }; askAgain = true }.disabled(askAgain)
                            }
                        }
                    }
                    .card()
                    Text("It uses your own account and plan, and can only work on that one widget, not on your files.").foregroundStyle(Theme.secondary)
                }
                VStack(alignment: .leading, spacing: 10) {
                    VStack(spacing: 0) {
                        row("Connect new apps by itself", "When you install another AI app, W1dget adds itself to that app's settings.") {
                            Toggle("Connect new apps by itself", isOn: Binding(get: { model.connections.isAutomatic }, set: { model.connections.isAutomatic = $0; if $0 { model.lookForApps() } })).labelsHidden().toggleStyle(.switch).controlSize(.mini)
                        }
                        Divider()
                        row("Let AI apps make widgets", "Turn this off to shut every app out. Only apps on this Mac can connect.") {
                            Toggle("Let AI apps make widgets", isOn: Binding(get: { model.settings.mcpEnabled }, set: { on in model.updateSettings { $0.mcpEnabled = on } })).labelsHidden().toggleStyle(.switch).controlSize(.mini)
                        }
                        if developer {
                            Divider()
                            row("Address") { Text(model.endpoint).textSelection(.enabled) }
                            Divider()
                            row("Port", "After changing it, connect your apps again.") {
                                TextField("Port", text: $port).labelsHidden().multilineTextAlignment(.trailing).frame(width: 70)
                                Button("Change") { if let newPort { model.updateSettings { $0.mcpPort = newPort } } }.disabled(newPort == nil)
                            }
                        }
                    }
                    .card()
                }
            }
            .padding(24)
        }
        .onAppear { port = String(model.settings.mcpPort); model.service.refresh(); model.connections.seen() }
        .onDisappear { model.connections.forgetOutcomes() }
        .task { await model.maker.locateAgents() }
    }

    private func row<Control: View>(_ title: String, _ detail: String? = nil, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail { Text(detail).font(Theme.small).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            control()
        }
        .padding(.horizontal, 16).padding(.vertical, 11).frame(minHeight: 46)
    }
}

private extension View {
    func card() -> some View {
        background(Theme.field, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line) }
    }
}

/// Every command the user has allowed, and the way to take it back.
struct PermissionsSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var opened: String?

    var body: some View {
        let permissions = model.permissions
        if permissions.isEmpty {
            EmptyPage(title: "No widget may run anything on your Mac",
                      text: "Some widgets need to, for example to show how full your disk is. W1dget then shows you exactly what would run, and nothing happens until you allow it. What you allowed is listed here, so you can take it back.")
        } else {
            list(permissions)
        }
    }

    private func list(_ permissions: [AppModel.Permission]) -> some View {
        Form {
            Section {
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
                Text("They run with your own permissions, also while W1dget is closed.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// A page with nothing on it yet says what it is for.
struct EmptyPage<Actions: View>: View {
    let title: String, text: String
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: 14) {
            Pocket(width: 84).padding(.bottom, 4)
            Text(title).font(Theme.section).multilineTextAlignment(.center)
            Text(text).foregroundStyle(Theme.secondary).multilineTextAlignment(.center).lineSpacing(2)
            actions.padding(.top, 4)
        }
        .frame(maxWidth: 360)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 40)
    }
}

extension EmptyPage where Actions == EmptyView {
    init(title: String, text: String) { self.init(title: title, text: text) { EmptyView() } }
}

/// The names agents give themselves, as people know them.
enum AgentName {
    static func friendly(_ raw: String) -> String {
        let name = raw.lowercased()
        let known = [("claude-code", "Claude Code"), ("claude-ai", "Claude"), ("codex", "Codex"), ("cursor", "Cursor"),
                     ("visual studio code", "VS Code"), ("vscode", "VS Code"), ("windsurf", "Windsurf"), ("t3", "T3 Code"), ("gemini", "Gemini CLI"), ("grok", "Grok"),
                     ("opencode", "OpenCode"), ("copilot", "GitHub Copilot"), ("zed", "Zed"), ("antigravity", "Antigravity"), ("kiro", "Kiro"),
                     ("lm-studio", "LM Studio"), ("lmstudio", "LM Studio"), ("goose", "Goose")]
        return known.first { name.contains($0.0) }?.1 ?? raw
    }
}
