import AppKit
import Foundation
import W1dgetCore

@MainActor
final class AppModel: ObservableObject {
    @Published var integrations: [AgentIntegration]
    @Published var trustPolicy: TrustPolicy {
        didSet {
            trustPolicyStore.save(trustPolicy)
        }
    }
    @Published private(set) var widgets: [WidgetRecord] = []
    @Published var selectedWidgetID: String?
    @Published var lastError: String?

    let paths: W1dgetPaths
    let store: WidgetStore
    let runtimeSettings = RuntimeSettings()

    private let trustPolicyStore: TrustPolicyStore
    private var mcpServer: LocalMCPServer?
    private let panelCoordinator: WidgetPanelCoordinator
    private let setupService = AgentSetupService()

    init() {
        do {
            let paths = try W1dgetPaths()
            let store = WidgetStore(paths: paths)
            self.paths = paths
            self.store = store
            self.trustPolicyStore = TrustPolicyStore(rootDirectory: paths.rootDirectory)
            self.trustPolicy = trustPolicyStore.load()
            self.panelCoordinator = WidgetPanelCoordinator(store: store)
            self.integrations = AgentIntegrationCatalog.defaults()

            if let examplesURL = Bundle.module.url(forResource: "ExampleWidgets", withExtension: nil) {
                try store.installExamples(from: examplesURL)
            }

            refresh(syncPanels: true)
            startMCPServer()
            observeSystemLifecycle()
        } catch {
            fatalError("Unable to initialize W1dget: \(error.localizedDescription)")
        }
    }

    var activeWidgetIDs: Set<String> {
        panelCoordinator.activeWidgetIDs
    }

    func refresh(syncPanels: Bool = false) {
        do {
            widgets = try store.loadWidgets()
            if selectedWidgetID == nil {
                selectedWidgetID = widgets.first?.id
            }
            if syncPanels {
                panelCoordinator.sync(with: widgets)
            }
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func publish(_ record: WidgetRecord, force: Bool = false) {
        do {
            let updated = try store.publish(id: record.id, trustPolicy: trustPolicy, force: force)
            panelCoordinator.show(updated)
            refresh()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func approveAndPublish(_ record: WidgetRecord) {
        trustPolicy.approvedPermissions.formUnion(record.manifest.requestedPermissionKinds)
        publish(record, force: true)
    }

    func hide(_ record: WidgetRecord) {
        do {
            let updated = try store.hide(id: record.id)
            panelCoordinator.hide(id: updated.id)
            refresh()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func reload(_ record: WidgetRecord) {
        panelCoordinator.reload(id: record.id)
    }

    func reveal(_ record: WidgetRecord) {
        NSWorkspace.shared.activateFileViewerSelecting([record.bundleURL])
    }

    func openWidgetsFolder() {
        NSWorkspace.shared.open(paths.widgetsDirectory)
    }

    func configureAgent(_ integration: AgentIntegration) {
        do {
            let message = try setupService.configure(integration)
            lastError = message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Configured \(integration.id.rawValue)." : message
            integrations = AgentIntegrationCatalog.defaults()
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func observeSystemLifecycle() {
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refresh(syncPanels: true)
                self?.panelCoordinator.recoverVisibleWindows()
            }
        }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.panelCoordinator.recoverVisibleWindows()
            }
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refresh(syncPanels: true)
                self?.panelCoordinator.recoverVisibleWindows()
            }
        }
    }

    private func startMCPServer() {
        do {
            let server = LocalMCPServer(store: store, trustPolicyStore: trustPolicyStore)
            try server.start()
            self.mcpServer = server
            lastError = nil
        } catch {
            lastError = "MCP server could not start on 127.0.0.1:47631. It may already be running: \(error.localizedDescription)"
        }
    }
}
