import SwiftUI

@main
struct W1dgetApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = WorkbenchModel()

    var body: some Scene {
        WindowGroup("W1dget Workbench") {
            WorkbenchView()
                .environmentObject(model)
                .frame(minWidth: 860, minHeight: 560)
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("Reload Widgets") {
                    model.refresh(syncPanels: true)
                }
                .keyboardShortcut("r", modifiers: [.command])

                Button("Open Widgets Folder") {
                    model.openWidgetsFolder()
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
    }
}
