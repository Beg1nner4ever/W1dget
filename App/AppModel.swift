import AppKit
import Observation
import UniformTypeIdentifiers
import W1dgetKit
import WidgetKit

/// The app's state. It only shows and edits what's in the shared store: the background service
/// does all fetching, so closing the app changes nothing on the desktop.
@MainActor
@Observable
final class AppModel {
    let store = SpecStore()
    let service: ServiceManager
    let maker: WidgetMaker
    let connections = Connections()
    @ObservationIgnored let pictures = Pictures()
    private let approvals = CommandApprovals()
    /// Draws scripts. It has no command runner: commands only ever run in the service.
    private let resolver = DataResolver()

    private(set) var documents: [WidgetDocument] = []
    /// What the window shows.
    enum Place: Hashable { case widgets, gallery, widget(UUID) }
    var place = Place.widgets {
        didSet {
            guard place != oldValue else { return }
            previewVersion = nil
            variantID = nil
            if case .widget = oldValue { giveBackMemory() }
        }
    }
    var selection: UUID? {
        get { if case .widget(let id) = place { id } else { nil } }
        set { place = newValue.map(Place.widget) ?? .widgets }
    }
    /// A widget's page takes a lot more memory than the pictures around it, and the system leaves
    /// freed memory with the app until asked.
    private func giveBackMemory() {
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            malloc_zone_pressure_relief(nil, 0)
        }
    }
    /// The variant shown in the detail view.
    var variantID: UUID?
    /// An earlier version being looked at.
    var previewVersion: WidgetVersion?
    var showsConnect = false { didSet { if !showsConnect { connectReason = .any } } }
    /// Why the sheet is open: for any app, or because asking in W1dget itself needs one that can do that.
    enum ConnectReason { case any, making }
    var connectReason = ConnectReason.any
    /// The first minute with W1dget. Someone who already has widgets doesn't need it.
    var showsWelcome = false
    /// The page Settings opens on.
    var settingsPage = SettingsPage.general
    var search = ""
    /// Set to put the cursor in the search field.
    var wantsSearch = false
    /// Set to put the cursor in the composer.
    var wantsComposer = false
    /// A first request, waiting for the user to agree to use their agent for it.
    var pendingRequest: PendingRequest?
    struct PendingRequest: Identifiable {
        let id = UUID()
        let text: String, widget: UUID?, sent: () -> Void
    }
    private(set) var favorites = Set((UserDefaults.standard.stringArray(forKey: "favorites") ?? []).compactMap(UUID.init))
    var pendingDeletion: WidgetDocument?
    var pendingRename: WidgetDocument?
    /// The widget whose "put it on your desktop" steps are showing.
    var placing: WidgetDocument?
    /// The widget whose earlier versions are showing.
    var history: WidgetDocument?
    /// Widgets from files, which do nothing until the user adds them.
    var imports: [WidgetImport] = []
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
        maker = WidgetMaker(store: store)
        documents = store.list()
        watchers = [
            DirectoryWatcher(store.specsDirectory) { [weak self] in self?.reload() },
            DirectoryWatcher(store.cacheDirectory, coalesce: 0.2) { [weak self] in self?.dataChanged() },
            DirectoryWatcher(store.root, coalesce: 0.2) { [weak self] in self?.service.refresh() },
        ].compactMap { $0 }
        connections.endpoint = { [weak self] in self?.endpoint ?? "" }
        if !UserDefaults.standard.bool(forKey: WelcomeView.key) {
            if documents.isEmpty { showsWelcome = true } else { UserDefaults.standard.set(true, forKey: WelcomeView.key) }
        }
        maker.onEnd = { [weak self] in self?.ended($0) ?? nil }
    }

    /// Called once the window is up. SwiftUI creates the model in the middle of its first update,
    /// where anything that can run the main run loop, such as waiting for a process, may crash.
    func start() {
        guard !started else { return }
        started = true
        service.startIfNeeded()
        checkExtension()
        pictures.keep(only: Set(documents.map(\.id)))
        lookForApps()
        Task {
            // The service may still be starting.
            for _ in 0..<20 where service.state != .running { try? await Task.sleep(for: .milliseconds(500)); service.refresh() }
            refreshStale()
        }
    }

    /// Notices AI apps that were installed or removed. Runs at launch and each time the window is used again.
    func lookForApps() {
        Task {
            await connections.look()
            await maker.locateAgents()
            // The welcome does this in front of the user first.
            if !showsWelcome, settings.mcpEnabled { await connections.connectFound() }
        }
    }

    /// Widgets that aren't on the desktop have nobody asking for their web data, so the window does.
    func refreshStale() {
        guard service.state == .running else { return }
        for instance in documents.flatMap(\.instances) where fetching[instance.id] == nil && !instance.spec.dataSources.isEmpty {
            guard approvals.pending(in: instance.spec).isEmpty else { continue }
            let age = Date().timeIntervalSince(savedContext(instance).fetchedAt)
            if age > Double(instance.spec.effectiveRefreshMinutes * 60) { fetch(instance.id) }
        }
    }

    func endWelcome() {
        UserDefaults.standard.set(true, forKey: WelcomeView.key)
        connections.forgetOutcomes()
        connections.seen()
        showsWelcome = false
        place = .widgets
    }

    var selected: WidgetDocument? { documents.first { $0.id == selection } }

    func reload() {
        let before = Set(documents.map(\.id))
        documents = store.list()
        // An agent may have deleted one, whose pictures must not stay behind.
        let now = Set(documents.map(\.id))
        if !before.isSubset(of: now) {
            pictures.keep(only: now)
            if let history, !now.contains(history.id) { self.history = nil }
            if let placing, !now.contains(placing.id) { self.placing = nil }
        }
        if let selection, !documents.contains(where: { $0.id == selection }) { self.selection = nil }
    }

    // MARK: Asking

    /// Has the user's agent make a widget, or change one. `sent` runs once the request is on its way.
    func ask(_ text: String, changing widget: UUID? = nil, sent: @escaping () -> Void) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        guard let agent = maker.agent else {
            // Somewhere unusual, perhaps. The user asked for it now, so their own shell may be asked too.
            Task {
                await maker.locateAgents(askingShell: true)
                if maker.agent == nil { connectReason = .making; showsConnect = true } else { ask(text, changing: widget, sent: sent) }
            }
            return
        }
        service.refresh()
        guard service.state == .running, settings.mcpEnabled, service.status?.mcp == .listening(port: settings.mcpPort) else {
            errorMessage = service.state == .starting ? "W1dget is still starting. Try again in a few seconds."
                : "Making widgets needs W1dget's background service, with agents allowed. Turn them on in Settings."
            return
        }
        guard hasAgreed(to: agent) else {
            pendingRequest = PendingRequest(text: text, widget: widget, sent: sent)
            return
        }
        maker.make(text, changing: widget.flatMap(store.load), endpoint: endpoint)
        sent()
    }

    func confirmRequest(_ request: PendingRequest) {
        if let agent = maker.agent { UserDefaults.standard.set(true, forKey: Self.agreement(agent)) }
        pendingRequest = nil
        ask(request.text, changing: request.widget, sent: request.sent)
    }

    static func agreement(_ agent: LocalAgent) -> String { "agreedTo.\(agent.rawValue)" }
    func hasAgreed(to agent: LocalAgent) -> Bool { UserDefaults.standard.bool(forKey: Self.agreement(agent)) }

    func retry(_ job: WidgetMaker.Job) {
        ask(job.request, changing: job.isChange ? job.widget : nil) { [maker] in maker.dismiss(job.id) }
    }

    private func ended(_ job: WidgetMaker.Job) -> JobUndo? {
        // Stopping leaves everything as it was, and so does a change that failed halfway. A new
        // widget that was nearly there when its agent gave up is worth keeping.
        var needsAccess = false
        if case .needsAccess = job.state { needsAccess = true }
        let undo = job.state == .stopped || needsAccess || (job.state != .done && job.isChange) ? putBack(job, note: "Undid an unfinished change") : nil
        reload()
        guard !NSApp.isActive else { return undo }
        if case .needsAccess(let names) = job.state {
            WidgetNotifier.post(title: "W1dget can't reach \(names.isEmpty ? "that data" : names.formatted(.list(type: .or)))",
                                body: "Open W1dget to continue in \(job.agent.name) with your own connections.")
        }
        guard job.state == .done else { return undo }
        let name = documents.first { $0.id == job.widget }?.spec.name ?? "Your widget"
        WidgetNotifier.post(title: job.isChange ? "\(name) is updated" : "\(name) is ready", body: job.reply)
        return undo
    }

    func continueInTerminal(_ job: WidgetMaker.Job) {
        do {
            try maker.continueInTerminal(job)
            maker.dismiss(job.id)
        } catch { errorMessage = "\(job.agent.name) couldn't be opened. Copy the request and paste it there instead." }
    }

    func undo(_ job: WidgetMaker.Job) {
        if putBack(job, note: "Undid a change") == .changedSince {
            errorMessage = "This widget has been changed again since, so it was left as it is. Its earlier versions are still there to go back to."
        }
        maker.dismiss(job.id)
    }

    @discardableResult
    private func putBack(_ job: WidgetMaker.Job, note: String) -> JobUndo? {
        let made = store.job(job.id)?.after
        var result: JobUndo?
        attempt("Couldn't put the widget back.") { result = try store.undoJob(job.id, note: note) }
        guard result == .undone, let made else { return result }
        store.load(made.id)?.instances.forEach { fetch($0.id) }
        revokeUnused(in: made.spec)
        return result
    }

    /// The app is about to close with agents still at work.
    func quit() { for job in maker.stopAll() { putBack(job, note: "Stopped a change") } }

    /// Takes a search that found nothing to the composer.
    func askInstead() {
        UserDefaults.standard.set(search, forKey: "draft")
        search = ""
        place = .widgets
        wantsComposer = true
    }

    // MARK: Favorites

    func isFavorite(_ doc: WidgetDocument) -> Bool { favorites.contains(doc.id) }

    func toggleFavorite(_ doc: WidgetDocument) {
        if favorites.remove(doc.id) == nil { favorites.insert(doc.id) }
        UserDefaults.standard.set(favorites.map(\.uuidString), forKey: "favorites")
    }

    // MARK: Desktop

    /// Whether a W1dget of this size on the desktop shows whatever is chosen here. One that got its
    /// own choice in macOS's Edit panel keeps that.
    func canSwap(_ family: WidgetFamilyKind, live: Bool) async -> Bool {
        let kind = live ? WidgetKinds.live : WidgetKinds.regular
        #if DEBUG
        // Lets a script see the page for a widget that is on the desktop, which only a person can put there.
        if UserDefaults.standard.bool(forKey: "debugPlaced") { return true }
        #endif
        let placed: Int = await withCheckedContinuation { done in
            WidgetCenter.shared.getCurrentConfigurations { result in
                done.resume(returning: ((try? result.get()) ?? []).filter { $0.kind == kind && $0.family == family.widgetFamily }.count)
            }
        }
        return store.followsDesktopChoice(family: family, live: live, placed: placed)
    }

    /// What such a place shows now.
    func onDesktop(_ family: WidgetFamilyKind, live: Bool) -> WidgetInstance? { store.desktopChoice(family: family, live: live) }

    func showOnDesktop(_ instance: WidgetInstance, family: WidgetFamilyKind) {
        let live = instance.spec.effectiveLiveSeconds != nil
        store.setDesktopChoice(instance.id, family: family, live: live)
        reloadDesktop()
        ChronoReloader.reload(kind: live ? WidgetKinds.live : WidgetKinds.regular)
    }

    // MARK: Gallery

    @ObservationIgnored private var previews: [String: ScriptEngine.Output] = [:]

    /// A ready-made widget with live data, fetched once each time the app runs. Ones that read the
    /// Mac show sample values, because nothing runs before the user has allowed it.
    func preview(_ item: GalleryItem) async -> ScriptEngine.Output {
        if let done = previews[item.id] { return done }
        var spec = item.spec
        spec.dataSources.removeAll(where: \.isCommand)
        var order = PictureOrder(spec: item.spec, context: DataContext(values: item.sample), family: item.size, dark: false, scale: 1, fetches: true)
        order.onlyOutput = true
        let output: ScriptEngine.Output
        if let drawn = await pictures.draw(item.id, order)?.output { output = drawn } else {
            var context = await resolver.resolve(spec)
            for (id, value) in item.sample { context.values[id] = value }
            output = await resolver.render(item.spec, context: context)
        }
        let context = output.context
        // Without a connection, try again next time.
        if context.errors.isEmpty { previews[item.id] = output }
        return output
    }

    // MARK: Pictures

    @ObservationIgnored private var freshPictures = Set<String>()

    private func pixels(_ scale: Double) -> Double { scale * (NSScreen.main?.backingScaleFactor ?? 2) }

    /// A ready-made widget for the overview: last time's picture first, then one with today's data,
    /// drawn once each time the app runs. Ones that read the Mac show sample values.
    func picture(of item: GalleryItem, show: (Pictures.Shown) -> Void) async {
        let dark = SystemLook.shared.isDark, key = "gallery-\(item.id)-\(item.size.rawValue)-\(dark ? "dark" : "light")"
        if let last = pictures.last(key) { show(.init(image: last)); if freshPictures.contains(key) { return } }
        let order = PictureOrder(spec: item.spec, context: DataContext(values: item.sample), family: item.size, dark: dark, scale: pixels(1), fetches: true)
        guard let shown = await pictures.draw(key, order), !Task.isCancelled else { return }
        show(shown)
        // Without a connection, try again next time; a running timer has to be drawn each time.
        if !shown.hasProblem, shown.output == nil { freshPictures.insert(key) }
    }

    /// One of the user's widgets, from the data the service saved.
    func picture(of doc: WidgetDocument, version: WidgetVersion? = nil, family: WidgetFamilyKind, scale: Double = 1, show: (Pictures.Shown) -> Void) async {
        guard documents.contains(where: { $0.id == doc.id }) else { return }
        var instance = WidgetInstance(document: doc)
        // An earlier version comes with the options it had then.
        if let version { instance.document.spec = version.spec }
        let dark = SystemLook.shared.isDark
        let key = "\(doc.id)-\(version.map { "v\($0.id)-" } ?? "")\(family.rawValue)-\(dark ? "dark" : "light")"
        if let last = pictures.last(key) { show(.init(image: last)) }
        let order = PictureOrder(spec: instance.spec, context: store.context(savedContext(instance), for: instance), family: family, dark: dark, scale: pixels(scale))
        if let shown = await pictures.draw(key, order) {
            if !Task.isCancelled { show(shown) }
        } else if !Task.isCancelled {
            guard let output = await render(instance) else { return }
            if !Task.isCancelled { show(.init(hasProblem: !output.context.errors.isEmpty, output: output)) }
        }
    }

    // MARK: Data

    private func dataChanged() {
        revision += 1
        for (id, asked) in fetching {
            if let at = store.loadCache(id)?.fetchedAt, at >= asked.addingTimeInterval(-1) { fetching[id] = nil }
        }
    }

    /// The versions still kept of a widget. Pictures of older ones go.
    func versions(of id: UUID) -> [WidgetVersion] {
        let versions = store.versions(of: id)
        pictures.keep(versions: Set(versions.map(\.id)), of: id)
        return versions
    }

    /// The instance as the desktop draws it, from the data the service saved. Nil when it is no longer wanted.
    func render(_ instance: WidgetInstance, spec: WidgetSpec? = nil) async -> ScriptEngine.Output? {
        var instance = instance
        // An earlier version comes with the options it had then.
        if let spec { instance.document.spec = spec }
        let context = store.context(savedContext(instance), for: instance)
        guard instance.spec.hasScript else { return ScriptEngine.Output(spec: instance.spec, context: context) }
        var order = PictureOrder(spec: instance.spec, context: context, family: .medium, dark: false, scale: 1)
        order.onlyOutput = true
        if let output = await pictures.draw(instance.id.uuidString, order)?.output { return output }
        guard !Task.isCancelled else { return nil }
        return await resolver.render(instance.spec, context: context)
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

    struct Permission: Identifiable {
        let id: String, command: String?, widgets: [String]
    }

    /// Every command that may run, with the widgets that use it.
    var permissions: [Permission] {
        _ = revision
        let used = documents.flatMap { doc in doc.spec.dataSources.filter(\.isCommand).map { ($0.command, doc.spec.name) } }
        return approvals.all(known: used.map(\.0)).map { hash, command in
            Permission(id: hash, command: command, widgets: Set(used.filter { $0.0 == command }.map(\.1)).sorted())
        }
    }

    func revoke(_ permission: Permission) {
        approvals.revoke(hash: permission.id)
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
        revokeUnused(in: doc.spec)
        reloadDesktop()
    }

    /// A widget's permissions go with it, unless another widget runs the same.
    private func revokeUnused(in spec: WidgetSpec) {
        let used = Set(documents.flatMap(\.spec.dataSources).map(\.command))
        for source in spec.dataSources where source.isCommand && !used.contains(source.command) { approvals.revoke(source.command) }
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
            let context = await resolver.owned(by: instance.document.id, in: store).rerunScripts(instance.spec, context: store.context(savedContext(instance), for: instance))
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

    @discardableResult
    func add(_ spec: WidgetSpec, note: String) -> WidgetDocument {
        var doc = WidgetDocument(prompts: [], spec: spec)
        doc.spec.name = freeName(spec.name)
        attempt("Couldn't add the widget.") { try store.save(doc, note: note) }
        // A widget that waits for permission has nothing to fetch yet.
        if pendingCommands(doc).isEmpty { fetch(doc.id) }
        if !showsWelcome { selection = doc.id }
        return doc
    }

    func duplicate(_ doc: WidgetDocument) { add(doc.spec, note: "Copy of \(doc.spec.name)") }

    func rename(_ doc: WidgetDocument, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != doc.spec.name, var current = store.load(doc.id) else { return }
        current.spec.name = name
        save(current, note: "Renamed to \(name)")
    }

    /// Two widgets with one name can't be told apart in the desktop's widget list.
    private func freeName(_ name: String) -> String {
        let taken = Set(documents.map { $0.spec.name.lowercased() })
        guard taken.contains(name.lowercased()) else { return name }
        return (2...).lazy.map { "\(name) \($0)" }.first { !taken.contains($0.lowercased()) } ?? name
    }

    /// Changes one of the widget's own options, such as its city.
    func setOption(_ id: String, _ value: JSONValue, of doc: WidgetDocument) {
        guard var current = store.load(doc.id), let index = current.spec.parameters.firstIndex(where: { $0.id == id }),
              current.spec.parameters[index].coerce(nil) != value else { return }
        let label = current.spec.parameters[index].label
        current.spec.parameters[index].defaultValue = value
        store.removeCachedData(for: doc.id)
        attempt("Couldn't save the change.") { try store.save(current, note: "Changed \(label.lowercased())") }
        fetch(doc.id)
    }

    // MARK: Files

    static let fileType = UTType(exportedAs: "com.beg1nner.w1dget.widget", conformingTo: .json)

    /// Saves the design, without the data it shows, for someone else to open.
    func share(_ doc: WidgetDocument) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [Self.fileType]
        panel.nameFieldStringValue = doc.spec.name
        let options = doc.spec.parameters.map { "\($0.label): \($0.coerce(nil).plainText)" }
        panel.message = "Saves the design" + (options.isEmpty ? "" : ", with your options (\(options.joined(separator: ", ").prefix(120)))")
            + (doc.spec.dataSources.contains(where: \.isCommand) ? ", and the commands it runs." : ".") + " Not your keys, or what it shows."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try Data(doc.spec.prettyJSON.utf8).write(to: url, options: .atomic) } catch { errorMessage = error.localizedDescription }
    }

    func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [Self.fileType, .json]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        panel.urls.forEach(openFile)
    }

    func openFile(_ url: URL) {
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            imports.append(WidgetImport(spec: try WidgetMCPServer.validatedSpec(json: text)))
        } catch {
            errorMessage = "“\(url.lastPathComponent)” isn't a widget W1dget can read."
        }
    }

    // MARK: Settings

    var endpoint: String { "http://127.0.0.1:\(settings.mcpPort)/mcp" }

    func updateSettings(_ change: (inout ServiceSettings) -> Void) {
        var new = settings
        change(&new)
        // Shown as changed only when the service will see it: one of these shuts apps out.
        do { try store.saveSettings(new); settings = new } catch { errorMessage = "Couldn't save the setting. \(error.localizedDescription)" }
    }

    // MARK: Links

    /// `w1dget://widget/<id>` shows a widget, `w1dget://gallery` the ready-made ones; other links tapped in a widget open where they belong.
    func open(_ url: URL) -> Bool {
        if url.isFileURL { openFile(url); return true }
        guard url.scheme == "w1dget" else { return false }
        #if DEBUG
        if url.host == "debug" { openDebugLink(url); return true }
        #endif
        if url.host == "widget", let id = UUID(uuidString: url.lastPathComponent), let instance = store.instance(id) {
            reload()
            selection = instance.document.id
            variantID = instance.variant?.id
        } else if url.host == "gallery" {
            place = .gallery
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
        // An extension left from before an update, or a stale copy macOS remembers: fix it once without asking.
        if problem != nil, !triedRepair {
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

extension WidgetFamilyKind {
    var widgetFamily: WidgetFamily {
        switch self { case .small: .systemSmall; case .medium: .systemMedium; case .large: .systemLarge; case .extraLarge: .systemExtraLarge }
    }
}
