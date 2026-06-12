import Foundation

#if canImport(ServiceManagement)
import ServiceManagement
#endif

@MainActor
final class RuntimeSettings: ObservableObject {
    @Published private(set) var launchAtLoginStatus = "Unavailable"
    @Published var lastError: String?

    init() {
        refresh()
    }

    func refresh() {
        #if canImport(ServiceManagement)
        if #available(macOS 13.0, *) {
            launchAtLoginStatus = "\(SMAppService.mainApp.status)"
        } else {
            launchAtLoginStatus = "Requires macOS 13 or newer"
        }
        #else
        launchAtLoginStatus = "ServiceManagement unavailable"
        #endif
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        #if canImport(ServiceManagement)
        guard #available(macOS 13.0, *) else {
            lastError = "Launch at login requires macOS 13 or newer."
            return
        }

        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            lastError = nil
            refresh()
        } catch {
            lastError = "Launch at login is available only from a bundled, signed app: \(error.localizedDescription)"
            refresh()
        }
        #else
        lastError = "ServiceManagement is unavailable in this build."
        #endif
    }
}
