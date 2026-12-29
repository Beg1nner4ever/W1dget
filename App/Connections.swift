import AppKit
import Observation
import W1dgetKit

/// The AI apps on this Mac, and which of them can already use W1dget.
@MainActor
@Observable
final class Connections {
    struct Outcome { var ok: Bool, text: String }

    private(set) var states: [String: AgentApp.State]?
    private(set) var working: Set<String> = []
    private(set) var outcomes: [String: Outcome] = [:]
    /// Apps that are really here, not only settings left by them.
    private(set) var installed: Set<String> = []
    /// Apps the user disconnected, or didn't want to hear about: never connected without asking.
    /// (The older "declinedApps" also held everything a skipped welcome left open, so it isn't read.)
    private(set) var declined = Set(UserDefaults.standard.stringArray(forKey: "keptOutApps") ?? [])
    /// Connected without a click, and not yet seen by the user.
    private(set) var news = UserDefaults.standard.stringArray(forKey: "newlyConnectedApps") ?? [] {
        didSet { UserDefaults.standard.set(news, forKey: "newlyConnectedApps") }
    }
    /// Whether apps are connected as soon as they are found.
    var isAutomatic = UserDefaults.standard.object(forKey: "connectsApps") as? Bool ?? true {
        didSet { UserDefaults.standard.set(isAutomatic, forKey: "connectsApps") }
    }
    /// When an app was connected while it was open: it reads its settings only when it starts.
    private var changedWhileOpen = UserDefaults.standard.dictionary(forKey: "changedWhileOpen") as? [String: Date] ?? [:] {
        didSet { UserDefaults.standard.set(changedWhileOpen, forKey: "changedWhileOpen") }
    }

    @ObservationIgnored var endpoint: () -> String = { "" }
    private var home: URL {
        #if DEBUG
        // A folder that stands in for the user's, so a script can show any set of apps.
        if let path = UserDefaults.standard.string(forKey: "debugHome") { return URL(fileURLWithPath: path) }
        #endif
        return FileManager.default.homeDirectoryForCurrentUser
    }
    private var bridge: String { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/w1dget-mcp").path }

    func state(_ app: AgentApp) -> AgentApp.State { states?[app.id] ?? .missing }
    /// On this Mac, or connected. Settings a removed app left behind don't count.
    private func isHere(_ app: AgentApp) -> Bool { installed.contains(app.id) || state(app) == .connected }
    var found: [AgentApp] { AgentApp.all.filter(isHere) }
    var missing: [AgentApp] { AgentApp.all.filter { !isHere($0) } }
    var unconnected: [AgentApp] { found.filter { state($0) != .connected } }
    /// One to suggest on the home page, never one that was turned down.
    var suggestion: AgentApp? { unconnected.first { !declined.contains($0.id) && outcomes[$0.id] == nil } }

    /// Reads which apps are here and what their settings say. Changes nothing.
    func look() async {
        let endpoint = endpoint(), bridge = bridge, home = home
        let (now, here) = await Task.detached(priority: .utility) {
            (Dictionary(uniqueKeysWithValues: AgentApp.all.map { ($0.id, $0.state(endpoint: endpoint, bridge: bridge, home: home)) }),
             Set(AgentApp.all.filter { $0.isInstalled(home: home) }.map(\.id)))
        }.value
        if now != states { states = now }
        if here != installed { installed = here }
    }

    /// Connects every app that is installed and has no W1dget entry yet. One that is there but
    /// switched off or changed was touched by someone, so that stays a question.
    func connectFound() async {
        guard isAutomatic, !InstallLocation.isElsewhere else { return }
        for app in found where state(app) == .found && installed.contains(app.id) && !declined.contains(app.id) && outcomes[app.id] == nil {
            await connect(app)
            if state(app) == .connected, !news.contains(app.id) { news.append(app.id) }
        }
    }

    func seen() { news = [] }

    /// Whether the app has to be opened again before it can use W1dget.
    func needsReopening(_ app: AgentApp) -> Bool {
        guard let changed = changedWhileOpen[app.id] else { return false }
        return app.running.contains { ($0.launchDate ?? .distantPast) < changed }
    }

    func connect(_ app: AgentApp) async {
        guard working.insert(app.id).inserted else { return }
        do {
            _ = try await app.connect(endpoint: endpoint(), bridge: bridge, home: home)
            outcomes[app.id] = nil
            allow(app)
            if !app.running.isEmpty { changedWhileOpen[app.id] = Date() }
        } catch { outcomes[app.id] = Outcome(ok: false, text: error.localizedDescription) }
        await look()
        working.remove(app.id)
    }

    func connect(_ apps: [AgentApp]) async { for app in apps { await connect(app) } }

    func disconnect(_ app: AgentApp) async {
        guard working.insert(app.id).inserted else { return }
        do {
            try await app.disconnect(endpoint: endpoint(), bridge: bridge, home: home)
            outcomes[app.id] = nil
            news.removeAll { $0 == app.id }
            // It was disconnected on purpose, so don't connect or suggest it again.
            decline(app)
        } catch { outcomes[app.id] = Outcome(ok: false, text: error.localizedDescription) }
        await look()
        working.remove(app.id)
    }

    func decline(_ app: AgentApp) {
        declined.insert(app.id)
        UserDefaults.standard.set(declined.sorted(), forKey: "keptOutApps")
    }

    private func allow(_ app: AgentApp) {
        guard declined.remove(app.id) != nil else { return }
        UserDefaults.standard.set(declined.sorted(), forKey: "keptOutApps")
    }

    func forgetOutcomes() { outcomes = [:] }
}

extension AgentApp {
    @MainActor var running: [NSRunningApplication] { bundleIDs.flatMap(NSRunningApplication.runningApplications(withBundleIdentifier:)) }

    /// The app's own icon, when it has a window.
    @MainActor var icon: NSImage? {
        bundleIDs.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first.map { NSWorkspace.shared.icon(forFile: $0.path) }
    }
}

extension LocalAgent {
    var app: AgentApp? { AgentApp.all.first { $0.id == rawValue } }
}
