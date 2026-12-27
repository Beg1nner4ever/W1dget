import SwiftUI
import W1dgetKit

struct SettingsView: View {
    let updates: Updates

    var body: some View {
        TabView {
            GeneralSettingsView(updates: updates).tabItem { Label("General", systemImage: "gearshape") }
            SecretsSettingsView().frame(height: 420).tabItem { Label("Keys", systemImage: "key") }
            NotificationsSettingsView().frame(height: 520).tabItem { Label("Notifications", systemImage: "bell") }
        }
        .frame(width: 540)
    }
}

struct GeneralSettingsView: View {
    @Environment(AppModel.self) private var model
    let updates: Updates
    @State private var port = ""
    @State private var checksForUpdates = false

    private var newPort: Int? {
        Int(port).flatMap { (1024...65535).contains($0) && $0 != model.settings.mcpPort ? $0 : nil }
    }

    var body: some View {
        Form {
            Section {
                Toggle("Run in the background", isOn: Binding(
                    get: { model.service.isOn },
                    set: { $0 ? model.service.turnOn() : model.service.turnOff() }
                ))
                LabeledContent("Status", value: status)
                if model.service.state == .needsApproval {
                    Button("Open Login Items…") { model.service.openLoginItems() }
                }
                if model.service.isOn {
                    Button("Restart") { model.service.restart() }
                }
            } header: { Text("Background service") } footer: {
                Text("Serves your agents and runs the commands you allowed, also when this app is closed. It starts when you log in.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Let agents connect", isOn: Binding(
                    get: { model.settings.mcpEnabled }, set: { on in model.updateSettings { $0.mcpEnabled = on } }
                ))
                LabeledContent("Port") {
                    HStack {
                        TextField("Port", text: $port).labelsHidden().multilineTextAlignment(.trailing).frame(width: 80)
                        Button("Change") { if let newPort { model.updateSettings { $0.mcpPort = newPort } } }.disabled(newPort == nil)
                    }
                }
                LabeledContent("Address") { Text(model.endpoint).textSelection(.enabled) }
            } header: { Text("Agents") } footer: {
                Text("Only programs on this Mac can connect. After changing the port, connect your agents again.").foregroundStyle(.secondary)
            }
            if updates.isAvailable {
                Section("Updates") {
                    Toggle("Check automatically", isOn: $checksForUpdates)
                        .onChange(of: checksForUpdates) { updates.checksAutomatically = $1 }
                    LabeledContent("Version \(updates.version)") { Button("Check Now") { updates.check() } }
                }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { checksForUpdates = updates.checksAutomatically; port = String(model.settings.mcpPort); model.service.refresh() }
    }

    private var status: String {
        switch model.service.state {
        case .running: "Running since \(model.service.status?.startedAt.formatted(date: .abbreviated, time: .shortened) ?? "")"
        case .starting: "Starting"
        case .off: "Off"
        case .needsApproval: "Waiting for you to allow it in Login Items"
        case .failed(let why): why
        }
    }
}
