import SwiftUI
import W1dgetKit

/// The AI apps found on this Mac, each with the one thing to do about it. Used when welcoming
/// someone, in the connect sheet and in Settings.
struct AppsList: View {
    @Environment(AppModel.self) private var model
    @DeveloperMode private var developer
    var allowsDisconnecting = false

    var body: some View {
        let connections = model.connections
        VStack(spacing: 0) {
            ShutOut()
            if connections.states == nil {
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Looking for apps on this Mac…").foregroundStyle(Theme.secondary); Spacer() }.padding(16)
            } else if connections.found.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("No AI app found on this Mac").font(Theme.group)
                    Text("Get one below, open it once and sign in. It then shows up here by itself.").foregroundStyle(Theme.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            ForEach(connections.found) { app in
                if app.id != connections.found.first?.id { Divider().padding(.leading, 60) }
                AppRow(app: app, allowsDisconnecting: allowsDisconnecting)
            }
        }
        .background(Theme.field, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line) }
        // An app installed or signed in to meanwhile appears without anyone pressing a button.
        .task { while !Task.isCancelled { await connections.look(); try? await Task.sleep(for: .seconds(3)) } }
    }
}

struct AppIcon: View {
    let app: AgentApp
    var size: CGFloat = 32

    var body: some View {
        if let icon = app.icon {
            Image(nsImage: icon).resizable().frame(width: size, height: size).accessibilityHidden(true)
        } else {
            // Command line tools have no icon of their own. A letter tells them apart.
            Text(app.name.prefix(1))
                .font(.system(size: size * 0.48, weight: .bold, design: .rounded)).foregroundStyle(Theme.accent)
                .frame(width: size * 0.82, height: size * 0.82)
                .background(Theme.selection, in: RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}

private struct AppRow: View {
    @Environment(AppModel.self) private var model
    let app: AgentApp
    let allowsDisconnecting: Bool

    var body: some View {
        let state = model.connections.state(app), outcome = model.connections.outcomes[app.id]
        HStack(spacing: 12) {
            AppIcon(app: app)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(Theme.group)
                Text(outcome?.text ?? line(state))
                    .foregroundStyle(outcome?.ok == false ? Theme.danger : Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 12)
            if model.connections.working.contains(app.id) {
                ProgressView().controlSize(.small).frame(width: 84)
            } else if state == .connected {
                if allowsDisconnecting {
                    Menu {
                        Button("Connect again") { act { await $0.connect(app) } }
                        Button("Disconnect", role: .destructive) { act { await $0.disconnect(app) } }
                    } label: { MenuLabel("Connected") }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .foregroundStyle(Theme.accent)
                    .accessibilityLabel("\(app.name) is connected")
                } else {
                    Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                }
            } else {
                Button(state == .outdated ? "Repair" : outcome?.ok == false ? "Try again" : "Connect") { act { await $0.connect(app) } }
                    .buttonStyle(.soft)
                    .accessibilityLabel("Connect \(app.name)")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private func act(_ body: @escaping (Connections) async -> Void) { Task { await body(model.connections) } }

    private func line(_ state: AgentApp.State) -> String {
        if state == .outdated { return "Its connection needs a repair." }
        if let used = lastUsed { return used }
        return app.maker == nil ? "Ask for widgets in its chats." : "Ask in its chats, or right here in W1dget."
    }

    /// When it last talked to W1dget.
    private var lastUsed: String? {
        (model.service.status?.clients ?? [:]).filter { AgentName.friendly($0.key) == app.name }.values.max()
            .map { "Last used \($0.formatted(.relative(presentation: .named)))." }
    }
}

/// Apps that aren't here yet, and the way in for any app W1dget doesn't know.
struct MoreApps: View {
    @Environment(AppModel.self) private var model
    @State private var copied = false

    var body: some View {
        HStack(spacing: 18) {
            Menu {
                ForEach(model.connections.missing) { app in Link(app.name, destination: app.website) }
            } label: { MenuLabel("Get another app") }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            Button(copied ? "Address copied" : "Copy address for an app that isn't listed") {
                copyToPasteboard(model.endpoint)
                copied = true
                Task { try? await Task.sleep(for: .seconds(3)); copied = false }
            }
            .buttonStyle(.plainLink)
            .help("Paste it where that app adds connectors, tools or MCP servers.")
            Spacer(minLength: 0)
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(Theme.accent)
    }
}

/// Asking in W1dget itself runs an app of the user's, and only two can be limited to widgets.
private struct MakersNeeded: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let others = model.connections.found.filter { $0.maker == nil && model.connections.state($0) == .connected }
        HStack(alignment: .top, spacing: 16) {
            Pocket(width: 54)
            VStack(alignment: .leading, spacing: 6) {
                Text("Asking here needs Claude Code or Codex").font(Theme.title)
                Text("Install one of them, open it once and sign in. W1dget then finds it by itself, and your request stays in the box.")
                    .foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        HStack(spacing: 10) {
            ForEach(AgentApp.all.filter { $0.maker != nil }) { app in
                Link("Get \(app.name)", destination: app.website).buttonStyle(.soft)
            }
        }
        if let other = others.first {
            Text("\(other.name) is connected: open it and ask for the widget there.").fixedSize(horizontal: false, vertical: true)
        }
        Button("See all apps") { model.connectReason = .any }.buttonStyle(.plainLink).foregroundStyle(Theme.accent)
    }
}

/// Said above the list when no app can get through, however well it is connected.
private struct ShutOut: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if !model.settings.mcpEnabled {
            line("AI apps are not allowed to make widgets right now.", "Allow them") { model.updateSettings { $0.mcpEnabled = true } }
        } else if model.service.state == .off {
            line("W1dget's updates are paused, so apps can't reach it.", "Turn on") { model.service.turnOn() }
        } else if case .failed(_)? = model.service.status?.mcp, model.service.state == .running {
            line("Something else uses W1dget's place on this Mac, so apps can't reach it.", "Try again") { model.service.restart() }
        }
    }

    @ViewBuilder
    private func line(_ text: String, _ button: String, _ action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.warning).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(button, action: action).buttonStyle(.soft)
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        Divider()
    }
}

struct ConnectView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let connections = model.connections
        VStack(alignment: .leading, spacing: 18) {
          if model.connectReason == .making { MakersNeeded() } else {
            HStack(spacing: 16) {
                Pocket(connections.unconnected.isEmpty && !connections.found.isEmpty ? .happy : .calm, width: 54)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your AI apps").font(Theme.title)
                    Text("Connect one, then ask it for a widget in your own words. It uses your own account with that app.")
                        .foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            ScrollView { AppsList(allowsDisconnecting: true).padding(1) }.frame(maxHeight: 380).fixedSize(horizontal: false, vertical: true)
            MoreApps()
          }
            HStack {
                Spacer()
                if model.connectReason == .any, connections.unconnected.count > 1 {
                    Button("Connect all \(connections.unconnected.count)") { Task { await connections.connect(connections.unconnected) } }
                        .buttonStyle(.soft).disabled(!connections.working.isEmpty)
                }
                Button("Done") { dismiss() }.buttonStyle(.soft(.main)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 560)
        .background(Theme.canvas)
        .foregroundStyle(Theme.text)
        .font(Theme.body)
        .onDisappear { connections.forgetOutcomes(); Task { await model.maker.locateAgents() } }
    }
}
