import Foundation
import Observation
import W1dgetKit
import WidgetKit

/// The app's state. It only shows and edits what's in the shared store: the background service
/// does all fetching, so closing the app changes nothing on the desktop.
@MainActor
@Observable
final class AppModel {
    let store = SpecStore()
    let service: ServiceManager
    private let approvals = CommandApprovals()
    /// Draws scripts. It has no command runner: commands only ever run in the service.
    private let resolver = DataResolver()

    private(set) var documents: [WidgetDocument] = []
    var selection: UUID? {
        didSet { if selection != oldValue { previewVersion = nil; variantID = nil } }
    }
    /// The variant shown in the detail view.
    var variantID: UUID?
    /// An earlier version being looked at.
    var previewVersion: WidgetVersion?
    var showsConnect = false
    var pendingDeletion: WidgetDocument?
    var errorMessage: String?
    /// Bumped when data, state or approvals change, so views redraw from the store.
    private(set) var revision = 0
    /// Widgets waiting for the service to answer a refresh, with when it was asked.
    private(set) var fetching: [UUID: Date] = [:]
    private(set) var settings: ServiceSettings
    private(set) var extensionProblem: ExtensionProblem?
    private(set) var isRepairing = false
    private var triedRepair = false
    private var started = false
    private var watchers: [DirectoryWatcher] = []

    init() {
        store.prepareDirectories()
        settings = store.loadSettings()
        service = ServiceManager(store: store)
        documents = store.list()
        watchers = [
            DirectoryWatcher(store.specsDirectory) { [weak self] in self?.reload() },
            DirectoryWatcher(store.cacheDirectory, coalesce: 0.2) { [weak self] in self?.dataChanged() },
            DirectoryWatcher(store.root, coalesce: 0.2) { [weak self] in self?.service.refresh() },
        ].compactMap { $0 }
    }

    /// Called once the window is up. SwiftUI creates the model in the middle of its first update,
    /// where anything that can run the main run loop, such as waiting for a process, may crash.
    func start() {
        guard !started else { return }
        started = true
        service.startIfNeeded()
        checkExtension()
    }

    var selected: WidgetDocument? { documents.first { $0.id == selection } }

    func reload() {
        documents = store.list()
        if let selection, !documents.contains(where: { $0.id == selection }) { self.selection = nil }
    }

    // MARK: Data

    private func dataChanged() {
        revision += 1
        for (id, asked) in fetching {
            if let at = store.loadCache(id)?.fetchedAt, at >= asked.addingTimeInterval(-1) { fetching[id] = nil }
        }
    }

    /// The instance as the desktop draws it, from the data the service saved.
    func render(_ instance: WidgetInstance, spec: WidgetSpec? = nil) async -> ScriptEngine.Output {
        let context = savedContext(instance)
        return await resolver.render(spec ?? instance.spec, context: store.context(context, for: instance))
    }

    private func savedContext(_ instance: WidgetInstance) -> DataContext {
        var commands = store.loadCommandResults(instance.id)
        if instance.isVariant {
            let shared = store.loadCommandResults(instance.document.id)
            commands = commands?.merged(withFallback: shared) ?? shared
        }
        let cache = store.loadCache(instance.id)
        var context = commands?.merged(withFallback: cache) ?? cache ?? .empty
        // Each side reports only its own problems, so take the web ones from the cache.
        let mine = Set(instance.spec.dataSources.filter(\.needsService).map(\.id))
        for (id, error) in cache?.errors ?? [:] where !mine.contains(id) { context.errors[id] = error }
        // "Data from" means the newest of the two.
        context.fetchedAt = [commands?.fetchedAt, cache?.fetchedAt].compactMap { $0 }.max() ?? .distantPast
        return context
    }

    /// Asks the service for fresh data.
    func fetch(_ id: UUID) {
        guard service.state == .running else {
            errorMessage = "W1dget's background service is off, so there's no fresh data. Turn it on in Settings."
            return
        }
        let asked = Date()
        fetching[id] = asked
        store.send(ServiceRequest(.fetch, id))
        Task {
            // Commands may take 90 seconds; after that the service has given up too.
            try? await Task.sleep(for: .seconds(95))
            if fetching[id] == asked { fetching[id] = nil }
        }
    }

    func fetchAll() {
        for instance in documents.flatMap(\.instances) { fetch(instance.id) }
    }

    // MARK: Commands

    func pendingCommands(_ doc: WidgetDocument) -> [String] {
        _ = revision
        return approvals.pending(in: doc.spec)
    }

    func approve(_ commands: [String], for doc: WidgetDocument) {
        commands.forEach(approvals.approve)
        revision += 1
        for instance in doc.instances { fetch(instance.id) }
    }

    func revoke(_ command: String) {
        approvals.revoke(command)
        revision += 1
    }

    func isApproved(_ command: String) -> Bool {
        _ = revision
        return approvals.isApproved(command)
    }

    // MARK: Editing

    private func reloadDesktop() { WidgetCenter.shared.reloadAllTimelines() }

    private func attempt(_ what: String, _ body: () throws -> Void) {
        do { try body(); reload(); reloadDesktop() } catch { errorMessage = "\(what) \(error.localizedDescription)" }
    }

    func save(_ doc: WidgetDocument, note: String) {
        let sourcesChanged = store.load(doc.id)?.spec.dataSources != doc.spec.dataSources
        attempt("Couldn't save the widget.") { try store.save(doc, note: note) }
        if sourcesChanged { fetch(doc.id) }
    }

    func setAppearance(_ appearance: WidgetAppearance, of doc: WidgetDocument) {
        guard appearance != doc.spec.appearance else { return }
        var doc = doc
        doc.spec.appearance = appearance
        save(doc, note: appearance == .auto ? "Follows light and dark mode" : "Always \(appearance.rawValue)")
    }

    func delete(_ doc: WidgetDocument) {
        store.delete(doc.id)
        reload()
        reloadDesktop()
    }

    func restore(_ version: WidgetVersion, in doc: WidgetDocument) {
        attempt("Couldn't restore the version.") { try store.restore(version, in: doc.id) }
        previewVersion = nil
        fetch(doc.id)
    }

    /// Runs a button clicked in the preview, as a click on the desktop would.
    func perform(_ action: NodeAction, for instance: WidgetInstance) {
        guard action.changesState else { return fetch(instance.id) }
        store.perform(action, for: instance.id)
        Task {
            let context = await resolver.rerunScripts(instance.spec, context: store.context(savedContext(instance), for: instance))
            store.saveCache(context, for: instance.id)
            revision += 1
            reloadDesktop()
        }
    }

    func saveVariant(_ variant: WidgetVariant, in doc: WidgetDocument) {
        guard var current = store.load(doc.id) else { return }
        if let index = current.variants.firstIndex(where: { $0.id == variant.id }) {
            if current.variants[index].values != variant.values { store.removeCachedData(for: variant.id) }
            current.variants[index] = variant
        } else {
            current.variants.append(variant)
        }
        attempt("Couldn't save the variant.") { try store.save(current) }
        fetch(variant.id)
    }

    func deleteVariant(_ id: UUID, in doc: WidgetDocument) {
        guard var current = store.load(doc.id) else { return }
        current.variants.removeAll { $0.id == id }
        if variantID == id { variantID = nil }
        attempt("Couldn't delete the variant.") { try store.save(current); store.deleteInstanceData(id) }
    }

    func newVariantName(for doc: WidgetDocument) -> String {
        let taken = Set(doc.variants.map { $0.name.lowercased() })
        var n = doc.variants.count + 1
        while taken.contains("variant \(n)") { n += 1 }
        return "Variant \(n)"
    }

    func add(_ sample: SampleWidget) {
        let doc = WidgetDocument(prompts: [], spec: sample.spec)
        attempt("Couldn't add the sample.") { try store.save(doc, note: "Added from samples") }
        fetch(doc.id)
        selection = doc.id
    }

    func importFromWidgetForge() async {
        do {
            let found = try await WidgetForgeImport.documents()
            let have = Set(documents.map(\.spec))
            let new = found.filter { !have.contains($0.spec) }
            for doc in new { try store.save(doc, note: "Imported from WidgetForge") }
            reload()
            for doc in new { fetch(doc.id) }
            if new.isEmpty { errorMessage = found.isEmpty ? "WidgetForge has no widgets." : "Those widgets are already here." }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Settings

    var endpoint: String { "http://127.0.0.1:\(settings.mcpPort)/mcp" }

    func updateSettings(_ change: (inout ServiceSettings) -> Void) {
        change(&settings)
        store.saveSettings(settings)
    }

    // MARK: Links

    /// `w1dget://widget/<id>` shows a widget; other links tapped in a widget open where they belong.
    func open(_ url: URL) -> Bool {
        guard url.scheme == "w1dget" else { return false }
        if url.host == "widget", let id = UUID(uuidString: url.lastPathComponent), let instance = store.instance(id) {
            reload()
            selection = instance.document.id
            variantID = instance.variant?.id
        }
        return true
    }

    // MARK: Widget extension

    func checkExtension() {
        Task {
            let launched = await Task.detached { WidgetExtensionProcess.launchDate() }.value
            extensionChecked(runningSince: launched)
        }
    }

    private func extensionChecked(runningSince launched: Date?) {
        let problem = store.extensionProblem(extensionExecutable: WidgetExtension.executable, runningSince: launched)
        // Not serving is almost always a stale copy macOS remembers: fix it once without asking.
        if case .notServing = problem, !triedRepair {
            triedRepair = true
            repairExtension()
            return
        }
        extensionProblem = problem
    }

    func repairExtension() {
        guard !isRepairing else { return }
        isRepairing = true
        Task {
            await Task.detached {
                WidgetRegistrationRepair.repairIfStale()
                WidgetExtensionProcess.terminate()
            }.value
            reloadDesktop()
            try? await Task.sleep(for: .seconds(4))
            isRepairing = false
            checkExtension()
        }
    }
}

/// Copies widgets out of WidgetForge through its own MCP server, so no access to another app's
/// files is needed. WidgetForge has to be open.
enum WidgetForgeImport {
    struct Failure: LocalizedError { var errorDescription: String? }

    static func documents(endpoint: URL = URL(string: "http://127.0.0.1:7337/mcp")!) async throws -> [WidgetDocument] {
        let list = try await call("list_widgets", [:], endpoint)
        // With no widgets it answers in plain words instead of JSON.
        guard let rows = try? JSONSerialization.jsonObject(with: Data(list.utf8)) as? [[String: Any]] else { return [] }
        var out: [WidgetDocument] = []
        for id in rows.compactMap({ $0["id"] as? String }) {
            let text = try await call("get_widget", ["id": id], endpoint)
            guard let object = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], let spec = object["spec"] else { continue }
            var doc = WidgetDocument(prompts: object["requests"] as? [String] ?? [],
                                     spec: try JSONDecoder().decode(WidgetSpec.self, from: JSONSerialization.data(withJSONObject: spec)))
            for variant in object["variants"] as? [[String: Any]] ?? [] {
                guard let name = variant["name"] as? String else { continue }
                let values = try JSONDecoder().decode([String: JSONValue].self, from: JSONSerialization.data(withJSONObject: variant["values"] ?? [:]))
                doc.variants.append(WidgetVariant(name: name, values: values))
            }
            out.append(doc)
        }
        return out
    }

    private static func call(_ tool: String, _ arguments: [String: Any], _ endpoint: URL) async throws -> String {
        var request = URLRequest(url: endpoint, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": tool, "arguments": arguments],
        ] as [String: Any])
        guard let (data, _) = try? await URLSession.shared.data(for: request) else {
            throw Failure(errorDescription: "WidgetForge isn't answering. Open WidgetForge, then try again.")
        }
        guard let reply = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = reply["result"] as? [String: Any],
              let text = (result["content"] as? [[String: Any]])?.first?["text"] as? String else {
            throw Failure(errorDescription: "WidgetForge sent an answer W1dget doesn't understand.")
        }
        return text
    }
}
