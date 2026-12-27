import SwiftUI
import W1dgetKit

struct W1dgetApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()
    private let updates = Updates()

    var body: some Scene {
        Window("W1dget", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 860, minHeight: 560)
                .task {
                    model.start()
                    updates.start()
                }
                .onOpenURL { url in
                    // Links tapped in a widget arrive here; pass on the ones that aren't ours.
                    if !model.open(url) { NSWorkspace.shared.open(url) }
                }
        }
        .defaultSize(width: 1120, height: 740)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            W1dgetCommands(model: model)
            if updates.isAvailable {
                CommandGroup(after: .appInfo) { Button("Check for Updates…") { updates.check() } }
            }
        }

        Settings {
            SettingsView(updates: updates).environment(model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// `open -a W1dget --args -look dark` checks a look without changing the Mac's.
    func applicationWillFinishLaunching(_ notification: Notification) {
        switch UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["look"] as? String {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
    }

    /// The background service keeps widgets and agents going, so the app needn't linger.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct W1dgetCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Connect an Agent…") { model.showsConnect = true }
                .keyboardShortcut("n")
            Button("Import from WidgetForge…") { Task { await model.importFromWidgetForge() } }
        }
        CommandMenu("Widget") {
            Button("All Widgets") { model.selection = nil }
                .keyboardShortcut("[")
                .disabled(model.selection == nil)
            Button(model.selection == nil ? "Refresh All" : "Refresh") {
                if let instance = model.selectedInstance { model.fetch(instance.id) } else { model.fetchAll() }
            }
            .keyboardShortcut("r")
            .disabled(model.documents.isEmpty)
            Menu("Add Sample") {
                ForEach(SampleWidget.all) { sample in
                    Button(sample.spec.name) { model.add(sample) }
                }
            }
            Divider()
            Button("Delete Widget…") { model.pendingDeletion = model.selected }
                .disabled(model.selected == nil)
        }
    }
}

extension AppModel {
    /// The widget or variant in the detail view.
    var selectedInstance: WidgetInstance? {
        selected.map { doc in WidgetInstance(document: doc, variant: doc.variants.first { $0.id == variantID }) }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            Theme.border.frame(height: 1)
            Notices()
            if let doc = model.selected {
                DetailView(document: doc).id(doc.id)
            } else {
                HomeView()
            }
        }
        .background(Theme.bg)
        .foregroundStyle(Theme.text)
        .font(Theme.font(12))
        .tint(Theme.accentText)
        .toolbar { HeaderItems(model: model) }
        .toolbarBackground(Theme.bg, for: .windowToolbar)
        .toolbarBackground(.visible, for: .windowToolbar)
        .sheet(isPresented: $model.showsConnect) { ConnectView().environment(model) }
        .onChange(of: phase) {
            guard phase == .active else { return }
            model.service.refresh()
            model.checkExtension()
        }
        .alert("That didn't work", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.errorMessage ?? "") }
        .confirmationDialog("Delete “\(model.pendingDeletion?.spec.name ?? "")”?",
                            isPresented: Binding(get: { model.pendingDeletion != nil }, set: { if !$0 { model.pendingDeletion = nil } }),
                            presenting: model.pendingDeletion) { doc in
            Button("Delete", role: .destructive) { model.delete(doc) }
        } message: { _ in
            Text("This removes the widget and its history. Copies on your desktop go blank.")
        }
    }
}

/// The title bar: where you are, whether agents can connect, and the way to settings. Real
/// toolbar items, because anything merely drawn under a title bar doesn't get clicks.
struct HeaderItems: ToolbarContent {
    let model: AppModel

    var body: some ToolbarContent {
        plain(ToolbarItem(placement: .navigation) {
            if let doc = model.selected {
                HStack(spacing: 10) {
                    Button { model.selection = nil } label: {
                        Image(systemName: "chevron.left").frame(width: 24, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("All widgets (⌘[)")
                    .accessibilityLabel("All widgets")
                    Text(doc.spec.name).font(Theme.font(15, .bold)).lineLimit(1)
                }
                .foregroundStyle(Theme.text)
            } else {
                Wordmark(size: 18).padding(.leading, 6)
            }
        })
        // Without a window title nothing else pushes the status to the far end.
        if #available(macOS 26.0, *) {
            ToolbarSpacer(.flexible)
        } else {
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
        }
        plain(ToolbarItem(placement: .primaryAction) {
            HStack(spacing: 10) {
                ServicePill()
                SettingsLink { Image(systemName: "gearshape").frame(width: 24, height: 24).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.muted)
                    .help("Settings (⌘,)")
                    .accessibilityLabel("Settings")
            }
            .environment(model)
        })
    }

    /// Without the glass capsule newer macOS versions put behind toolbar items.
    @ToolbarContentBuilder
    private func plain(_ item: some ToolbarContent) -> some ToolbarContent {
        if #available(macOS 26.0, *) { item.sharedBackgroundVisibility(.hidden) } else { item }
    }
}

/// One glance: are agents able to reach W1dget? Click to connect one.
struct ServicePill: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button { model.showsConnect = true } label: {
            HStack(spacing: 7) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(title).fixedSize()
            }
            .font(Theme.font(11, .medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Theme.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.border))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Connect an agent")
    }

    private var ready: Bool {
        if model.service.state == .running, case .listening = model.service.status?.mcp { true } else { false }
    }

    private var title: String {
        switch model.service.state {
        case .off: return "service off"
        case .starting: return "starting"
        case .needsApproval: return "needs permission"
        case .failed: return "service stopped"
        case .running:
            switch model.service.status?.mcp {
            case .listening: return "ready for agents"
            case .failed: return "agents can't connect"
            case .off, nil: return "agents off"
            }
        }
    }

    private var color: Color {
        if ready { return Color(nsColor: .systemGreen) }
        return switch model.service.state {
        case .off: Theme.muted
        case .starting: Theme.warning
        default: model.settings.mcpEnabled ? Theme.danger : Theme.muted
        }
    }
}

/// Problems that need the user, each with the one button that fixes it.
struct Notices: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            switch model.service.state {
            case .needsApproval:
                notice("Allow W1dget to run in the background, so agents and your widgets work while this window is closed.", "open login items") { model.service.openLoginItems() }
            case .off:
                notice("The background service is off. Agents can't connect, and widgets that run commands won't update.", "turn on") { model.service.turnOn() }
            case .failed(let why):
                notice(why, "start it again") { model.service.turnOn() }
            case .running, .starting:
                if case .failed(let why)? = model.service.status?.mcp, model.service.state == .running {
                    notice("Agents can't connect. \(why)", "retry") { model.service.restart() }
                }
            }
            if let problem = model.extensionProblem {
                notice("\(problem.title). \(problem.detail)", model.isRepairing ? "repairing" : "fix it") { model.repairExtension() }
                    .disabled(model.isRepairing)
            }
        }
    }

    private func notice(_ text: String, _ button: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning).accessibilityHidden(true)
            Text(text).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            Button(button, action: action).buttonStyle(.bracket)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(Theme.raised)
        .overlay(alignment: .bottom) { Theme.border.frame(height: 1) }
    }
}
