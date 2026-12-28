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
    /// Apps the user said no to when W1dget offered to connect them.
    private(set) var declined = Set(UserDefaults.standard.stringArray(forKey: "declinedApps") ?? [])

    @ObservationIgnored var endpoint: () -> String = { "" }
    private var bridge: String { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/w1dget-mcp").path }

    func state(_ app: AgentApp) -> AgentApp.State { states?[app.id] ?? .missing }
    var found: [AgentApp] { AgentApp.all.filter { state($0) != .missing } }
    var missing: [AgentApp] { AgentApp.all.filter { state($0) == .missing } }
    var unconnected: [AgentApp] { found.filter { state($0) != .connected } }
    /// One to suggest on the home page, never one that was turned down.
    var suggestion: AgentApp? { unconnected.first { !declined.contains($0.id) && outcomes[$0.id] == nil } }

    /// Reads which apps are here and what their settings say. Changes nothing.
    func look() async {
        let endpoint = endpoint(), bridge = bridge
        let now = await Task.detached(priority: .utility) {
            Dictionary(uniqueKeysWithValues: AgentApp.all.map { ($0.id, $0.state(endpoint: endpoint, bridge: bridge)) })
        }.value
        if now != states { states = now }
    }

    func connect(_ app: AgentApp) async {
        guard working.insert(app.id).inserted else { return }
        do { outcomes[app.id] = Outcome(ok: true, text: try await app.connect(endpoint: endpoint(), bridge: bridge)) }
        catch { outcomes[app.id] = Outcome(ok: false, text: error.localizedDescription) }
        await look()
        working.remove(app.id)
    }

    func connect(_ apps: [AgentApp]) async { for app in apps { await connect(app) } }

    func disconnect(_ app: AgentApp) async {
        guard working.insert(app.id).inserted else { return }
        do {
            try await app.disconnect(endpoint: endpoint(), bridge: bridge)
            outcomes[app.id] = nil
            // It was disconnected on purpose, so don't suggest it again.
            decline(app)
        } catch { outcomes[app.id] = Outcome(ok: false, text: error.localizedDescription) }
        await look()
        working.remove(app.id)
    }

    func decline(_ app: AgentApp) {
        declined.insert(app.id)
        UserDefaults.standard.set(declined.sorted(), forKey: "declinedApps")
    }

    func forgetOutcomes() { outcomes = [:] }
}

extension AgentApp {
    /// The app's own icon, when it has a window.
    @MainActor var icon: NSImage? {
        bundleIDs.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first.map { NSWorkspace.shared.icon(forFile: $0.path) }
    }
}
