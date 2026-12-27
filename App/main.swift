import AppKit
import W1dgetKit

// One executable, two roles. launchd runs it with `--service` as the background service, which
// keeps the app's bundle identity: WidgetKit, the Keychain and the user's command
// approvals all work the same in both. Opened normally, it's the app, and closing it stops
// nothing on the desktop.
if CommandLine.arguments.contains(ServiceControl.argument) {
    BackgroundService.run()
} else {
    MainActor.assumeIsolated { InstallLocation.requireApplicationsFolder() }
    W1dgetApp.main()
}
