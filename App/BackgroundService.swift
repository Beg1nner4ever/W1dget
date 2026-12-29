import CoreGraphics
import Foundation
import os
import W1dgetKit
import WidgetKit

private let log = Logger(subsystem: "W1dget", category: "service")

/// The `--service` role: a `WidgetEngine` with no UI. It never creates an NSApplication, so
/// macOS doesn't count it as the app running: no Dock icon, and opening W1dget opens the app.
/// Keep AppKit and SwiftUI layout out of this process (see `Drawing`), or that breaks.
enum BackgroundService {
    @MainActor private static var engine: WidgetEngine?
    @MainActor private static var updateCheck: Timer?

    static func run() -> Never {
        MainActor.assumeIsolated {
            _ = BuildStamp.launched
            let store = SpecStore()
            let extensionExecutable = WidgetExtension.executable
            let engine = WidgetEngine(
                store: store,
                drawing: .helper(Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/w1dget-mcp")),
                version: Bundle.main.shortVersion,
                isPaused: { CGDisplayIsAsleep(CGMainDisplayID()) != 0 },
                statusNote: {
                    store.extensionProblem(extensionExecutable: extensionExecutable, runningSince: WidgetExtensionProcess.launchDate())?.message
                },
                needsPermission: { doc in
                    WidgetNotifier.post(title: "\(doc.spec.name) needs your permission",
                                        body: "It wants to read something on your Mac. Open W1dget to decide.")
                },
                reload: reload
            )
            Self.engine = engine
            engine.start()
            replaceOldExtension(store)
            exitWhenUpdated()
        }
        RunLoop.main.run()
        exit(0)
    }

    private static func reload(_ reload: WidgetEngine.Reload) {
        switch reload {
        case .scheduled:
            WidgetCenter.shared.reloadAllTimelines()
        case .now:
            // WidgetKit holds back reloads asked for by a process that isn't in front, which
            // this one never is. Someone is waiting, so ask chronod directly as well.
            WidgetCenter.shared.reloadAllTimelines()
            ChronoReloader.reload(kind: WidgetKinds.regular)
            ChronoReloader.reload(kind: WidgetKinds.live)
        case .live:
            ChronoReloader.reload(kind: WidgetKinds.live)
        }
    }

    /// macOS keeps the widget extension of the version before an update running. It then refuses what
    /// that one draws ("Bundle version did not match") and blanks the desktop for up to an hour.
    /// An update always restarts this service, so this is the moment to stop it.
    @MainActor
    private static func replaceOldExtension(_ store: SpecStore) {
        Task {
            // The second look is for an extension that macOS started while the app was being replaced.
            for wait in [2, 20] {
                try? await Task.sleep(for: .seconds(wait))
                let stopped = await Task.detached {
                    guard case .olderBuild? = store.extensionProblem(extensionExecutable: WidgetExtension.executable, runningSince: WidgetExtensionProcess.launchDate())
                    else { return false }
                    WidgetExtensionProcess.terminate()
                    return true
                }.value
                guard stopped else { continue }
                log.notice("stopped the widget extension of an older version")
                try? await Task.sleep(for: .seconds(1))
                reload(.now)
            }
        }
    }

    /// After an update the process still runs the old code. launchd keeps the service alive, so
    /// exiting is enough to come back as the new version.
    @MainActor
    private static func exitWhenUpdated() {
        updateCheck = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            guard let launched = BuildStamp.launched,
                  let installed = BuildStamp.modificationDate(of: Bundle.main.executableURL),
                  installed != launched, Date().timeIntervalSince(installed) > 20 else { return }
            log.info("a new version was installed; restarting")
            exit(0)
        }
        updateCheck?.tolerance = 20
    }
}

/// The widget extension inside this app's bundle.
enum WidgetExtension {
    static let executable: URL? = Bundle.main.builtInPlugInsURL
        .flatMap { Bundle(url: $0.appendingPathComponent("W1dgetWidget.appex")) }?.executableURL
}

extension Bundle {
    var shortVersion: String { object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
}
