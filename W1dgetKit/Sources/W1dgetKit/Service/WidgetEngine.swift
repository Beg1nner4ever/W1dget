import Foundation
import os

private let log = Logger(subsystem: "W1dget", category: "service")

/// The background service's work: serves MCP, fetches what the widget extension can't when
/// it's due (approved commands, web data that needs an API key), and answers requests from the app and from buttons on the desktop.
///
/// It has no UI and doesn't know about WidgetKit: the host passes `reload`, which makes the
/// engine testable and keeps the app optional once the service runs.
@MainActor
public final class WidgetEngine {
    public enum Reload: Sendable {
        /// New data on the widget's normal schedule.
        case scheduled
        /// Someone is waiting for it: a click, an edit, an AI client.
        case now
        /// A live widget's next value.
        case live
    }

    private let store: SpecStore
    private let approvals: CommandApprovals
    private let resolver: DataResolver
    private let drawing: Drawing
    private let version: String
    private let isPaused: () -> Bool
    private let statusNote: @Sendable () async -> String?
    private let needsPermission: (WidgetDocument) -> Void
    private let reload: (Reload) -> Void

    private var documents: [WidgetDocument] = []
    private var settings = ServiceSettings()
    private var status: ServiceStatus
    private var server: MCPHTTPServer?
    private var serverGeneration = 0
    private var lastRun: [UUID: Date] = [:]
    private var running: Set<UUID> = []
    /// Requests that arrived while the same widget was already being fetched.
    private var again: [UUID: ServiceRequest.Kind] = [:]
    private var scheduler: Task<Void, Never>?
    private var watchers: [DirectoryWatcher] = []

    /// - Parameters:
    ///   - drawing: how previews are drawn; see `Drawing` for why the service needs `.helper`.
    ///   - isPaused: true while live widgets needn't update (the display is asleep).
    ///   - needsPermission: an agent saved a widget with a command the user hasn't allowed yet.
    ///   - reload: asks WidgetKit to redraw the desktop widgets.
    public init(store: SpecStore, approvals: CommandApprovals = CommandApprovals(), resolver: DataResolver? = nil,
                drawing: Drawing = .inProcess,
                version: String = WidgetMCPServer.version, isPaused: @escaping () -> Bool = { false },
                statusNote: @escaping @Sendable () async -> String? = { nil },
                needsPermission: @escaping (WidgetDocument) -> Void = { _ in }, reload: @escaping (Reload) -> Void) {
        self.store = store
        self.approvals = approvals
        self.resolver = resolver ?? .withApprovedCommands(approvals)
        self.drawing = drawing
        self.version = version
        self.isPaused = isPaused
        self.statusNote = statusNote
        self.needsPermission = needsPermission
        self.reload = reload
        status = ServiceStatus(version: version)
    }

    public func start() {
        store.prepareDirectories()
        // Known clients survive a restart; everything else describes this process.
        status.clients = store.loadServiceStatus()?.clients ?? [:]
        documents = store.list()
        settings = store.loadSettings()
        restartServer()
        watchers = [
            DirectoryWatcher(store.specsDirectory) { [weak self] in self?.documentsChanged() },
            DirectoryWatcher(store.requestsDirectory) { [weak self] in self?.handleRequests() },
            // Settings live next to other files that change often, so compare before acting.
            DirectoryWatcher(store.root) { [weak self] in self?.settingsChanged() },
        ].compactMap { $0 }
        // Requests may have been left while the service was down.
        handleRequests()
        reschedule()
        log.info("service started, \(self.documents.count, privacy: .public) widget(s)")
    }

    public func stop() {
        scheduler?.cancel()
        watchers = []
        serverGeneration += 1
        server?.stop()
        server = nil
    }

    // MARK: MCP

    private func settingsChanged() {
        let new = store.loadSettings()
        guard new != settings else { return }
        settings = new
        restartServer()
    }

    private func restartServer() {
        serverGeneration += 1
        let generation = serverGeneration
        server?.stop()
        server = nil
        guard settings.mcpEnabled else { return setMCP(.off) }
        guard let port = UInt16(exactly: settings.mcpPort), port > 0 else {
            return setMCP(.failed("\(settings.mcpPort) isn't a valid port."))
        }
        let mcp = WidgetMCPServer(store: store, resolver: resolver, drawing: drawing, statusNote: statusNote, onClient: { [weak self] name in
            await self?.clientConnected(name)
        }) { [weak self] id in
            await self?.changedByClient(id)
        }
        let server = MCPHTTPServer(mcp: mcp, port: port) { [weak self] state in
            Task { @MainActor in self?.serverChanged(state, generation: generation) }
        }
        self.server = server
        server.start()
    }

    private func serverChanged(_ state: MCPHTTPServer.State, generation: Int) {
        // A callback from a replaced server says nothing about its successor.
        guard generation == serverGeneration else { return }
        switch state {
        case .stopped: setMCP(.off)
        case .listening(let port): setMCP(.listening(port: Int(port)))
        case .failed(let why):
            log.error("MCP server failed: \(why, privacy: .public)")
            setMCP(.failed(why))
            // Whatever holds the port may let go of it.
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(15))
                guard let self, self.serverGeneration == generation else { return }
                self.restartServer()
            }
        }
    }

    private func setMCP(_ mcp: ServiceStatus.MCP) {
        status.mcp = mcp
        store.saveServiceStatus(status)
    }

    private func clientConnected(_ name: String) {
        status.clients[name] = Date()
        // A client names itself, so don't let the list grow without bound.
        if status.clients.count > 12, let oldest = status.clients.min(by: { $0.value < $1.value })?.key {
            status.clients[oldest] = nil
        }
        store.saveServiceStatus(status)
    }

    /// An AI client created, updated or deleted a widget. The MCP server already fetched and
    /// saved its data; only what the service fetches for the desktop still needs a run.
    private func changedByClient(_ id: UUID?) async {
        documents = store.list()
        reload(.now)
        if let id, let doc = documents.first(where: { $0.id == id }) {
            if !approvals.pending(in: doc.spec).isEmpty { needsPermission(doc) }
            for instance in doc.instances { await run(.refresh, for: instance) }
        }
        reschedule()
    }

    // MARK: Changes

    private func documentsChanged() {
        documents = store.list()
        reschedule()
    }

    private func handleRequests() {
        for request in store.takeRequests() {
            guard let instance = store.instance(request.id) else { continue }
            Task {
                await run(request.kind, for: instance)
                // A variant shows its widget's output for commands that don't read its settings.
                if instance.isVariant { await run(request.kind, for: WidgetInstance(document: instance.document)) }
            }
        }
    }

    // MARK: Schedule

    private func interval(of spec: WidgetSpec) -> TimeInterval {
        spec.effectiveLiveSeconds.map(TimeInterval.init) ?? TimeInterval(spec.effectiveRefreshMinutes * 60)
    }

    /// What the widget extension can't fetch and the service may: approved commands, and web
    /// data that needs an API key.
    private func serviceSources(of instance: WidgetInstance) -> [DataSource] {
        instance.ownServiceSources.filter { !$0.isCommand || approvals.isApproved($0.command) }
    }

    /// When the service should next fetch for the widget; nil when it has nothing to fetch.
    func nextRun(of instance: WidgetInstance) -> Date? {
        guard !serviceSources(of: instance).isEmpty else { return nil }
        // After a restart, continue from the last result instead of running everything again.
        guard let last = lastRun[instance.id] ?? store.loadCommandResults(instance.id)?.fetchedAt else { return .distantPast }
        return last.addingTimeInterval(interval(of: instance.spec))
    }

    /// Sleeps until the next fetch is due, so an idle service costs nothing.
    private func reschedule() {
        scheduler?.cancel()
        scheduler = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let now = Date()
                var next = now.addingTimeInterval(15 * 60)
                let paused = self.isPaused()
                for instance in self.documents.flatMap(\.instances) where !self.running.contains(instance.id) {
                    guard let due = self.nextRun(of: instance) else { continue }
                    let live = instance.spec.effectiveLiveSeconds != nil
                    if live, paused {
                        next = min(next, now.addingTimeInterval(10))
                    } else if due <= now {
                        self.lastRun[instance.id] = now
                        Task { await self.run(.refresh, for: instance, scheduled: true) }
                        next = min(next, now.addingTimeInterval(self.interval(of: instance.spec)))
                    } else {
                        next = min(next, due)
                    }
                }
                let delay = max(next.timeIntervalSinceNow, 0.05)
                try? await Task.sleep(for: .seconds(delay), tolerance: .seconds(min(delay * 0.05, 10)))
            }
        }
    }

    // MARK: Fetching

    /// Fetches a widget's (or variant's) data and hands it to the desktop.
    func run(_ kind: ServiceRequest.Kind, for instance: WidgetInstance, scheduled: Bool = false) async {
        let id = instance.id
        guard !running.contains(id) else {
            // Don't drop a click that lands during a run: it asked for data newer than that.
            if !scheduled, again[id] != .fetch { again[id] = kind }
            return
        }
        var spec = instance.spec
        if kind == .refresh {
            spec.dataSources = serviceSources(of: instance)
            spec.layouts = []
            spec.background = .init()
            guard !spec.dataSources.isEmpty else { return }
        }
        running.insert(id)
        lastRun[id] = Date()
        let fresh = await resolver.owned(by: instance.document.id, in: store).resolve(spec, storedState: store.loadState(id), parameters: instance.parameterValues)
        running.remove(id)

        let live = instance.spec.effectiveLiveSeconds != nil
        // The widget may have been deleted meanwhile; don't leave files behind for it.
        if store.instance(id) != nil {
            let gotResults = saveServiceResults(fresh, for: instance)
            if kind == .fetch {
                store.saveCache(fresh.merged(withFallback: store.loadCache(id)), for: id)
            }
            if live { reload(.live) } else if kind == .fetch || gotResults { reload(scheduled ? .scheduled : .now) }
        }
        if let waiting = again.removeValue(forKey: id), let current = store.instance(id) {
            await run(waiting, for: current)
        }
    }

    /// Keeps each source's latest good value; a failed one keeps its previous value.
    /// Returns whether there is anything new.
    private func saveServiceResults(_ ctx: DataContext, for instance: WidgetInstance) -> Bool {
        let ids = Set(instance.ownServiceSources.map(\.id))
        guard !ids.isEmpty else { return false }
        let hasFresh = ctx.values.contains { ids.contains($0.key) }
        let previous = store.loadCommandResults(instance.id)
        var saved = ctx.merged(withFallback: previous)
        saved.values = saved.values.filter { ids.contains($0.key) }
        saved.sourceHealth = saved.sourceHealth.filter { ids.contains($0.key) }
        saved.errors = ctx.errors.filter { ids.contains($0.key) }
        // Only new output counts as a fetch; otherwise stale values would look fresh.
        saved.fetchedAt = hasFresh ? Date() : (previous?.fetchedAt ?? .distantPast)
        store.saveCommandResults(saved, for: instance.id)
        if !saved.errors.isEmpty {
            log.warning("\(saved.errors.count, privacy: .public) source(s) failed for widget \(instance.id, privacy: .public)")
        }
        return hasFresh
    }
}
