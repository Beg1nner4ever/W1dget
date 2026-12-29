import AppKit
import Sparkle

/// Updates from GitHub releases. Off in builds without a public key, such as local ones.
@MainActor
final class Updates {
    private let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
    let isAvailable: Bool
    private var started = false

    init() {
        isAvailable = !(Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? "").isEmpty
    }

    /// Called once the window is up, because Sparkle may open a window of its own right away.
    func start() {
        guard isAvailable, !started else { return }
        started = true
        controller.startUpdater()
    }

    var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    var checksAutomatically: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    func check() { controller.checkForUpdates(nil) }
}

/// The service and the widget extension are registered by path, so a copy that runs from the disk
/// image, or from the random folder macOS uses for fresh downloads, would break them later.
@MainActor
enum InstallLocation {
    static func isTemporary(_ path: String) -> Bool {
        path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/")
    }

    /// A copy that was built or unpacked somewhere. Other apps must not be pointed at it unasked.
    static var isElsewhere: Bool {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "debugHome") != nil { return false }
        #endif
        return !["/Applications/", FileManager.default.homeDirectoryForCurrentUser.path + "/Applications/"].contains { Bundle.main.bundlePath.hasPrefix($0) }
    }

    static func requireApplicationsFolder() {
        guard isTemporary(Bundle.main.bundlePath) else { return }
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Move W1dget to Applications first"
        alert.informativeText = "Drag W1dget into your Applications folder, then open it from there. Its background service needs a fixed place."
        alert.addButton(withTitle: "Quit")
        alert.runModal()
        exit(0)
    }
}
