import Foundation
import Observation
import os
import ServiceManagement
import W1dgetKit

private let log = Logger(subsystem: "W1dget", category: "app")

/// Turns the background service on and off, and keeps it on the installed version.
@MainActor
@Observable
final class ServiceManager {
    enum State: Equatable {
        case running
        case starting
        /// The user turned it off here.
        case off
        /// macOS is waiting for the user to allow it in Login Items.
        case needsApproval
        case failed(String)
    }

    private(set) var state: State = .starting
    private(set) var status: ServiceStatus?
    private let store: SpecStore
    private let agent = SMAppService.agent(plistName: ServiceControl.plistName)
    private var pending: Task<Void, Never>?

    /// Set when the user turned the service off, so opening the app doesn't turn it back on.
    private var turnedOff: Bool {
        get { UserDefaults.standard.bool(forKey: "serviceTurnedOff") }
        set { UserDefaults.standard.set(newValue, forKey: "serviceTurnedOff") }
    }

    init(store: SpecStore) { self.store = store }

    var isOn: Bool { state != .off }

    /// Registers the service on first launch, and restarts one left from an older version.
    func startIfNeeded() {
        guard !turnedOff else { state = .off; return }
        turnOn()
    }

    func turnOn() {
        turnedOff = false
        do {
            if agent.status != .enabled { try agent.register() }
        } catch where agent.status != .requiresApproval {
            log.error("registering the service failed: \(error.localizedDescription, privacy: .public)")
            state = .failed(error.localizedDescription)
            return
        } catch {}
        refresh()
        guard agent.status == .enabled else { return }
        if let status, status.isRunning, let built = status.executableModified,
           let installed = BuildStamp.modificationDate(of: Bundle.main.executableURL), abs(installed.timeIntervalSince(built)) > 1 {
            restart()
        } else if status?.isLeftBehind == true {
            restart()
        } else if status?.isRunning != true {
            // Registering already launches it; restarting now would kill it halfway up.
            launch(restart: false)
        }
    }

    func turnOff() {
        turnedOff = true
        pending?.cancel()
        Task {
            try? await agent.unregister()
            refresh()
        }
    }

    func restart() { launch(restart: true) }

    private func launch(restart: Bool) {
        state = .starting
        pending?.cancel()
        let old = status?.pid
        pending = Task {
            let isUnknown = await Task.detached { !ServiceControl.start(restart: restart) && ServiceControl.isUnknown() }.value
            // It may have been turned off while this waited, and must then stay off.
            if Task.isCancelled || turnedOff { return }
            if isUnknown {
                // macOS says it is registered, yet launchd has never heard of it: what is left when
                // the app was replaced or moved. Only registering it again helps.
                log.notice("the service was registered but unknown to launchd; registering it again")
                try? await agent.unregister()
                if Task.isCancelled || turnedOff { return }
                try? agent.register()
            }
            for tick in 0..<40 {
                try? await Task.sleep(for: .milliseconds(250))
                if Task.isCancelled || turnedOff { return }
                // Asking to start one that runs but can't be recognized changes nothing. Replace it.
                if tick == 16, !restart { await Task.detached { _ = ServiceControl.start(restart: true) }.value }
                if let new = store.loadServiceStatus(), new.isRunning, !restart || new.pid != old { break }
            }
            pending = nil
            refresh()
        }
    }

    /// Re-reads what the service last reported and whether it still runs.
    func refresh() {
        status = store.loadServiceStatus()
        if turnedOff { state = .off; return }
        switch agent.status {
        case .requiresApproval: state = .needsApproval
        case .enabled:
            if status?.isRunning == true {
                state = .running
            } else {
                state = pending == nil ? .failed("The background service isn't running.") : .starting
            }
        default: state = .failed("The background service isn't installed.")
        }
    }

    func openLoginItems() { SMAppService.openSystemSettingsLoginItems() }
}
