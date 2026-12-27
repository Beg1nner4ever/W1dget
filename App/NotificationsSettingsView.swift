import AppKit
import SwiftUI
import UserNotifications
import W1dgetKit

/// Settings for widget generated notifications and their recent activity.
struct NotificationsSettingsView: View {
    private let history = NotificationHistoryStore()
    @State private var preferences = WidgetNotificationPreferences()
    @State private var records: [WidgetNotificationRecord] = []
    @State private var isBlocked = false
    @State private var shown = 8
    /// Messages shown in full.
    @State private var opened: Set<String> = []

    private var notificationsEnabled: Binding<Bool> {
        Binding(
            get: { preferences.enabled },
            set: { value in
                preferences.enabled = value
                history.savePreferences(preferences)
            }
        )
    }

    private var soundEnabled: Binding<Bool> {
        Binding(
            get: { preferences.soundEnabled },
            set: { value in
                preferences.soundEnabled = value
                history.savePreferences(preferences)
            }
        )
    }

    var body: some View {
        Form {
            Section {
                Toggle("Let widgets notify me", isOn: notificationsEnabled)
                Toggle("Play a sound", isOn: soundEnabled).disabled(!preferences.enabled)
                if isBlocked {
                    HStack {
                        Label("macOS blocks W1dget's notifications.", systemImage: "bell.slash").foregroundStyle(Theme.warning)
                        Spacer()
                        Button("System Settings…", action: openSystemSettings)
                    }
                }
            } footer: {
                Text("Widgets can tell you when something happens, such as a timer ending. W1dget tells you when a widget you asked for is ready.").foregroundStyle(.secondary)
            }
            Section {
                if records.isEmpty { Text("Nothing yet.").foregroundStyle(.secondary) }
                ForEach(records.prefix(shown)) { record in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(record.title.isEmpty ? "No title" : record.title)
                            Spacer()
                            Text(record.createdAt, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
                        }
                        if !record.body.isEmpty {
                            Text(record.body).font(.callout).foregroundStyle(.secondary).lineLimit(opened.contains(record.id) ? nil : 2)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { if opened.remove(record.id) == nil { opened.insert(record.id) } }
                    .accessibilityElement(children: .combine)
                    .contextMenu { Button("Remove", role: .destructive) { remove([record]) } }
                }
                if records.count > shown { Button("Show more") { shown += 20 }.buttonStyle(.plainLink) }
            } header: {
                HStack {
                    Text("Recent")
                    Spacer()
                    if !records.isEmpty { Button("Clear", action: clearHistory).buttonStyle(.plainLink) }
                }
            }
        }
        .formStyle(.grouped)
        .task {
            preferences = history.preferences()
            while !Task.isCancelled { await refresh(); try? await Task.sleep(for: .seconds(5)) }
        }
        // Back from System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await refresh() } }
    }

    private func reload() { records = history.records() }

    private func refresh() async {
        reload()
        isBlocked = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    private func remove(_ recordsToRemove: [WidgetNotificationRecord]) {
        let ids = recordsToRemove.map(\.id)
        history.remove(ids: ids)
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: ids)
        center.removePendingNotificationRequests(withIdentifiers: ids)
        reload()
    }

    private func clearHistory() {
        let ids = records.map(\.id)
        history.clear()
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: ids)
        center.removePendingNotificationRequests(withIdentifiers: ids)
        reload()
    }

    private func openSystemSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") else { return }
        NSWorkspace.shared.open(url)
    }
}
