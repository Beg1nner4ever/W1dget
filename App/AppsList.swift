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
            // Command line tools have no icon of their own: their logo, on a tile the size of the others.
            Image("Logos/\(app.id)").resizable().scaledToFit()
                .frame(width: size * 0.6, height: size * 0.6)
                .frame(width: size * 0.82, height: size * 0.82)
                .background(.white, in: RoundedRectangle(cornerRadius: size * 0.19, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: size * 0.19, style: .continuous).strokeBorder(.black.opacity(0.12), lineWidth: 0.5) }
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
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(Theme.accent).accessibilityLabel("Connected")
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
        switch state {
        case .connected:
            if model.connections.needsReopening(app) { return "Quit and reopen \(app.name) once to finish." }
            return lastUsed ?? (app.maker == nil ? "Ready. Ask for a widget in a new chat." : "Ready. Ask in a new chat, or right here in W1dget.")
        case .outdated: return "Its connection was changed or switched off."
        case .found, .missing:
            return "Not connected."
        }
    }

    /// When it last talked to W1dget.
    private var lastUsed: String? {
        (model.service.status?.clients ?? [:]).filter { AgentName.friendly($0.key) == app.name }.values.max()
            .map { "Last used \($0.formatted(.relative(presentation: .named)))." }
    }
}

extension AgentApp {
    /// Menus show an image at its own size.
    @MainActor var menuIcon: Image {
        guard let image = (icon ?? NSImage(named: "Logos/\(id)"))?.copy() as? NSImage else { return Image(systemName: "sparkles") }
        image.size = NSSize(width: 16, height: 16)
        return Image(nsImage: image)
    }
}

/// What to say to a connected app, for someone who has never done it.
struct TryAsking: View {
    static let example = "Make me a desktop widget with tomorrow's weather"
    @State private var copied = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Try it: paste this in a new chat").font(Theme.small).foregroundStyle(Theme.secondary)
                Text("“\(Self.example)”").fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(copied ? "Copied" : "Copy") {
                copyToPasteboard(Self.example)
                copied = true
                Task { try? await Task.sleep(for: .seconds(3)); copied = false }
            }
            .buttonStyle(.soft)
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .background(Theme.selection.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Apps that aren't here yet, and the way in for any app W1dget doesn't know.
struct MoreApps: View {
    @Environment(AppModel.self) private var model
    @State private var copied = false

    var body: some View {
        HStack(spacing: 18) {
            Menu {
                Section("Get one that works with W1dget") {
                    ForEach(model.connections.missing) { app in
                        Link(destination: app.website) { Label { Text(app.name) } icon: { app.menuIcon } }
                    }
                }
                Section("For any other app with connectors or MCP servers") {
                    Button("Copy W1dget's address") {
                        copyToPasteboard(model.endpoint)
                        copied = true
                        Task { try? await Task.sleep(for: .seconds(3)); copied = false }
                    }
                }
            } label: { MenuLabel(copied ? "Address copied" : "Use another app") }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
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
                Link(destination: app.website) { HStack(spacing: 7) { AppIcon(app: app, size: 20); Text("Get \(app.name)") } }.buttonStyle(.soft)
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
                    Text(connections.isAutomatic ? "W1dget connects the ones it finds by itself. Ask any of them for a widget, in your own words."
                        : "Connect one, then ask it for a widget in your own words.")
                        .foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            ScrollView { AppsList(allowsDisconnecting: true).padding(1) }.frame(maxHeight: 380).fixedSize(horizontal: false, vertical: true)
            if connections.found.contains(where: { connections.state($0) == .connected }) { TryAsking() }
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
        .onAppear { connections.seen() }
        .onDisappear { connections.forgetOutcomes(); Task { await model.maker.locateAgents() } }
    }
}
