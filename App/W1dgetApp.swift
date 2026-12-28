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
                    delegate.model = model
                    model.start()
                    updates.start()
                }
                .onOpenURL { url in
                    // Links tapped in a widget arrive here; pass on the ones that aren't ours.
                    if !model.open(url) { NSWorkspace.shared.open(url) }
                }
        }
        .defaultSize(width: 1120, height: 740)
        .commands {
            W1dgetCommands(model: model)
            if updates.isAvailable {
                CommandGroup(after: .appInfo) { Button("Check for Updates…") { updates.check() } }
            }
        }

        Settings {
            SettingsView(updates: updates).environment(model).tint(Theme.accent)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?

    func applicationWillFinishLaunching(_ notification: Notification) { AppLook.current.apply() }

    /// The background service keeps widgets and agents going, so the app needn't linger, unless
    /// it is still having a widget made.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { model?.maker.isWorking != true }

    func applicationWillTerminate(_ notification: Notification) { model?.quit() }
}

struct W1dgetCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Widget") { model.place = .widgets; model.search = ""; model.wantsComposer = true }.keyboardShortcut("n")
            Button("Open Widget File…") { model.openFile() }.keyboardShortcut("o")
            Divider()
            Button("Connect an App…") { model.showsConnect = true }
        }
        CommandGroup(replacing: .help) {
            Button("Welcome to W1dget") { model.showsWelcome = true }
            Link("W1dget Website", destination: URL(string: "https://beg1nner.com/apps/w1dget")!)
            Link("Report a Problem", destination: URL(string: "https://github.com/Beg1nner4ever/W1dget/issues")!)
        }
        CommandGroup(before: .sidebar) {
            Button("My Widgets") { model.place = .widgets }.keyboardShortcut("1")
            Button("Gallery") { model.place = .gallery }.keyboardShortcut("2")
            Divider()
        }
        CommandMenu("Widget") {
            Button("Back") { model.selection = nil }.keyboardShortcut("[").disabled(model.selection == nil)
            Button("Refresh All") { model.fetchAll() }.keyboardShortcut("r", modifiers: [.command, .shift]).disabled(model.documents.isEmpty)
            Button("Refresh") { if let instance = model.selectedInstance { model.fetch(instance.id) } }
                .keyboardShortcut("r").disabled(model.selected == nil)
            Divider()
            Button("Put on Desktop…") { model.placing = model.selected }.keyboardShortcut("d").disabled(model.selected == nil)
            Button("Earlier Versions…") { model.history = model.selected }.disabled(model.selected == nil)
            Button("Rename…") { model.pendingRename = model.selected }.disabled(model.selected == nil)
            Button("Duplicate") { model.selected.map(model.duplicate) }.disabled(model.selected == nil)
            Button("Save as File…") { model.selected.map(model.share) }.disabled(model.selected == nil)
            Divider()
            Button("Delete…") { model.pendingDeletion = model.selected }.disabled(model.selected == nil)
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
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var newName = ""

    var body: some View {
        if model.showsWelcome {
            WelcomeView { model.endWelcome() }
                .background(Theme.canvas)
                .foregroundStyle(Theme.text)
                .font(Theme.body)
                .tint(Theme.accent)
                .onChange(of: phase) { if phase == .active { model.service.refresh() } }
                .modifier(Dialogs(newName: $newName))
        } else {
            main
        }
    }

    @ViewBuilder
    private var main: some View {
        @Bindable var model = model
        NavigationSplitView(columnVisibility: $columns) {
            Sidebar().navigationSplitViewColumnWidth(min: 190, ideal: 216, max: 280)
        } detail: {
            VStack(spacing: 0) {
                Notices()
                switch model.place {
                case .widgets:
                    HomeView().navigationTitle("My widgets").searchable(text: $model.search, prompt: "Search widgets")
                case .gallery:
                    GalleryView().navigationTitle("Gallery").searchable(text: $model.search, prompt: "Find a widget")
                case .widget:
                    if let doc = model.selected { DetailView(document: doc).id(doc.id).navigationTitle(doc.spec.name) }
                }
            }
            // Without this, a banner's wrapping text sets a minimum height, measured at its narrowest.
            // The window then lays everything out taller than itself, and the sidebar slides out of view.
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
            .background(Theme.canvas)
        }
        .foregroundStyle(Theme.text)
        .font(Theme.body)
        .tint(Theme.accent)
        .onChange(of: model.place) { old, new in
            // A widget gets the whole window; coming back restores the sidebar.
            if case .widget = new { columns = .detailOnly } else if case .widget = old { columns = .all }
            if case .widget = new {} else if case .widget = old {} else { model.search = "" }
        }
        .sheet(isPresented: $model.showsConnect) { ConnectView().environment(model) }
        .sheet(item: $model.history) { HistorySheet(document: $0).environment(model) }
        .sheet(item: Binding(get: { model.imports.first }, set: { if $0 == nil, !model.imports.isEmpty { model.imports.removeFirst() } })) {
            ImportSheet(item: $0).environment(model)
        }
        .sheet(item: $model.placing) { PlaceSheet(document: $0).environment(model) }
        .onChange(of: phase) {
            guard phase == .active else { return }
            model.service.refresh()
            model.checkExtension()
            model.lookForApps()
        }
        .modifier(Dialogs(newName: $newName))
    }
}

/// The questions the window can ask, whatever it shows.
private struct Dialogs: ViewModifier {
    @Environment(AppModel.self) private var model
    @Binding var newName: String

    private func isPresent<T>(_ path: ReferenceWritableKeyPath<AppModel, T?>) -> Binding<Bool> {
        Binding(get: { model[keyPath: path] != nil }, set: { if !$0 { model[keyPath: path] = nil } })
    }

    func body(content: Content) -> some View {
        content
            .alert("That didn't work", isPresented: isPresent(\.errorMessage)) {
                Button("OK", role: .cancel) {}
            } message: { Text(model.errorMessage ?? "") }
            .alert("Send this request to \(model.maker.agent?.name ?? "your agent")?", isPresented: isPresent(\.pendingRequest), presenting: model.pendingRequest) { request in
                Button("Send request") { model.confirmRequest(request) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("It runs on your own account and counts toward your plan. It gets your request and the widget it works on, not your other widgets or your files. After this, W1dget sends requests without asking.")
            }
            .alert("Rename widget", isPresented: isPresent(\.pendingRename), presenting: model.pendingRename) { doc in
                TextField("Name", text: $newName).onAppear { newName = doc.spec.name }
                Button("Rename") { model.rename(doc, to: newName) }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Delete “\(model.pendingDeletion?.spec.name ?? "")”?", isPresented: isPresent(\.pendingDeletion), presenting: model.pendingDeletion) { doc in
                Button("Delete", role: .destructive) { model.delete(doc) }
            } message: { _ in Text("This removes the widget and its earlier versions. Copies on your desktop go blank.") }
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: Binding(get: { Optional(model.place) }, set: { if let place = $0 { model.place = place } })) {
            Label("My widgets", systemImage: "square.grid.2x2").badge(model.documents.count).tag(AppModel.Place.widgets)
            Label("Gallery", systemImage: "books.vertical").tag(AppModel.Place.gallery)
            let favorites = model.documents.filter(model.isFavorite)
            if !favorites.isEmpty {
                Section("Favorites") {
                    ForEach(favorites) { doc in
                        Label(doc.spec.name, systemImage: "star").tag(AppModel.Place.widget(doc.id)).contextMenu { WidgetMenu(document: doc) }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) { StatusFooter() }
        .toolbar(removing: model.selection == nil ? nil : .sidebarToggle)
    }
}

/// One glance: does everything run? And the way to settings.
struct StatusFooter: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isFine ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(isFine ? Theme.accent : Theme.warning)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12, weight: .semibold))
                if let agent = model.maker.agent {
                    Text("Uses \(agent.name)").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                } else if model.maker.installed != nil {
                    Button("Connect an app…") { model.showsConnect = true }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Theme.accent)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            SettingsLink { Image(systemName: "gearshape").frame(width: 28, height: 28).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.secondary)
                .help("Settings (⌘,)")
                .accessibilityLabel("Settings")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var isFine: Bool { model.service.state == .running || model.service.state == .starting }

    private var title: String {
        switch model.service.state {
        case .running: "Updates are on"
        case .starting: "Starting…"
        case .off: "Updates are paused"
        case .needsApproval: "Needs your permission"
        case .failed: "Updates stopped"
        }
    }
}

/// Problems that need the user, each with the one button that fixes it.
struct Notices: View {
    @Environment(AppModel.self) private var model
    @DeveloperMode private var developer

    var body: some View {
        VStack(spacing: 0) {
            switch model.service.state {
            case .needsApproval:
                notice("Updates are paused. Allow W1dget in Login Items to keep widgets fresh while the app is closed.", "Open Login Items…") { model.service.openLoginItems() }
            case .off:
                notice("Updates are paused. Widgets that read your Mac won't change, and agents can't connect.", "Turn on") { model.service.turnOn() }
            case .failed:
                notice("W1dget's background service stopped, so widgets aren't updating.", "Start again") { model.service.turnOn() }
            case .running, .starting:
                if case .failed(let why)? = model.service.status?.mcp, model.service.state == .running {
                    notice(developer ? "Agents can't connect. \(why)" : "Agents can't connect to W1dget right now.", "Try again") { model.service.restart() }
                }
            }
            if model.extensionProblem != nil {
                notice("The widgets on your desktop are out of step with the app.", model.isRepairing ? "Fixing…" : "Fix it") { model.repairExtension() }
                    .disabled(model.isRepairing)
            }
        }
    }

    private func notice(_ text: String, _ button: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.warning).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            Button(button, action: action).buttonStyle(.soft)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 9)
        .background(Theme.warning.opacity(0.1))
    }
}
