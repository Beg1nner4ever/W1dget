import AppKit
import SwiftUI

/// Whether the Mac itself is in dark mode, also while the app has a look of its own.
@MainActor
@Observable
final class SystemLook {
    static let shared = SystemLook()
    private(set) var isDark = false

    private init() {
        read()
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { _ in
            // The setting is written just after this is sent.
            Task { @MainActor in try? await Task.sleep(for: .milliseconds(200)); SystemLook.shared.read() }
        }
    }

    private func read() { isDark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" }
}

/// Light, dark, or whatever the Mac uses. For W1dget's own windows: each widget has its own look.
enum AppLook: String, CaseIterable, Identifiable {
    case system, light, dark
    static let key = "appLook"

    var id: String { rawValue }
    var title: String { switch self { case .system: "Match my Mac"; case .light: "Light"; case .dark: "Dark" } }

    @MainActor static var current: AppLook {
        // `open -a W1dget --args -appLook dark` checks a look without changing the setting.
        UserDefaults.standard.string(forKey: key).flatMap(AppLook.init) ?? .system
    }

    @MainActor func apply() {
        NSApp.appearance = switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// Shows the widget code, data sources, addresses and commands that the app otherwise leaves out.
@propertyWrapper
struct DeveloperMode: DynamicProperty {
    static let key = "developerMode"
    @AppStorage(DeveloperMode.key) private var isOn = false
    var wrappedValue: Bool { get { isOn } nonmutating set { isOn = newValue } }
    var projectedValue: Binding<Bool> { $isOn }
}
