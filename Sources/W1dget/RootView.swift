import SwiftUI
import W1dgetCore

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationSplitView {
            List {
                NavigationLink {
                    ConnectAgentView()
                } label: {
                    Label("Connect Agent", systemImage: "point.3.connected.trianglepath.dotted")
                }

                NavigationLink {
                    TrustSettingsView()
                } label: {
                    Label("Trust", systemImage: "lock.shield")
                }

                NavigationLink {
                    WidgetGalleryView()
                } label: {
                    Label("Widgets", systemImage: "rectangle.3.group")
                }

                NavigationLink {
                    RuntimeView()
                } label: {
                    Label("Runtime", systemImage: "power")
                }
            }
            .navigationTitle("W1dget")
            .navigationSplitViewColumnWidth(240)
        } detail: {
            ConnectAgentView()
        }
    }
}

struct ConnectAgentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header(
                    title: "Connect your agent",
                    subtitle: "W1dget should handle MCP setup for you, then test that your agent can create widgets."
                )

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 16)], spacing: 16) {
                    ForEach(model.integrations) { integration in
                        AgentCard(integration: integration) {
                            model.configureAgent(integration)
                        }
                    }
                }

                if let error = model.lastError {
                    Text(error)
                        .foregroundStyle(error.localizedCaseInsensitiveContains("configured") ? .green : .orange)
                        .textSelection(.enabled)
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct TrustSettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section("Publishing Lane") {
                Picker("Default", selection: $model.trustPolicy.lane) {
                    ForEach(PublishingLane.allCases) { lane in
                        Text(lane.title).tag(lane)
                    }
                }
                .pickerStyle(.radioGroup)
            }

            Section("Already Approved Powers") {
                ForEach(WidgetPermissionKind.allCases) { permission in
                    Toggle(permission.rawValue, isOn: binding(for: permission))
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Trust")
    }

    private func binding(for permission: WidgetPermissionKind) -> Binding<Bool> {
        Binding {
            model.trustPolicy.approvedPermissions.contains(permission)
        } set: { isEnabled in
            if isEnabled {
                model.trustPolicy.approvedPermissions.insert(permission)
            } else {
                model.trustPolicy.approvedPermissions.remove(permission)
            }
        }
    }
}

struct WidgetGalleryView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header(
                    title: "Widget drafts",
                    subtitle: "Review, direct-publish, hide, reload, and reveal agent-created widget bundles."
                )

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 16)], spacing: 16) {
                    ForEach(model.widgets) { record in
                        WidgetCard(
                            record: record,
                            isActive: model.activeWidgetIDs.contains(record.id),
                            requiresApproval: model.trustPolicy.requiresApproval(for: record.manifest.requestedPermissionKinds),
                            publish: { model.publish(record) },
                            approveAndPublish: { model.approveAndPublish(record) },
                            hide: { model.hide(record) },
                            reload: { model.reload(record) },
                            reveal: { model.reveal(record) }
                        )
                    }
                }

                if model.widgets.isEmpty {
                    ContentUnavailableView(
                        "No Widgets",
                        systemImage: "rectangle.dashed",
                        description: Text("Create a .w1dget bundle or ask an agent to create one through MCP.")
                    )
                }

                if let error = model.lastError {
                    Text(error)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toolbar {
            Button {
                model.refresh(syncPanels: true)
            } label: {
                Label("Reload", systemImage: "arrow.clockwise")
            }

            Button {
                model.openWidgetsFolder()
            } label: {
                Label("Open Widgets Folder", systemImage: "folder")
            }
        }
    }
}

struct RuntimeView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section("Lifecycle") {
                LabeledContent("Launch at login", value: model.runtimeSettings.launchAtLoginStatus)
                Button("Enable launch at login") {
                    model.runtimeSettings.setLaunchAtLogin(true)
                }
                Button("Disable launch at login") {
                    model.runtimeSettings.setLaunchAtLogin(false)
                }
            }

            Section("Local Runtime") {
                LabeledContent("Widgets folder", value: model.paths.widgetsDirectory.path)
                LabeledContent("MCP endpoint", value: "http://127.0.0.1:47631/mcp")
            }

            if let error = model.runtimeSettings.lastError {
                Section("Status") {
                    Text(error)
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Runtime")
    }
}

private struct AgentCard: View {
    let integration: AgentIntegration
    let configure: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(integration.id.rawValue)
                    .font(.headline)
                Spacer()
                Image(systemName: integration.isDetected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(integration.isDetected ? .green : .secondary)
            }

            Text(integration.isDetected ? "Detected on this Mac" : "Not detected yet")
                .foregroundStyle(.secondary)

            Text(integration.setupCommand)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8))

            Button(integration.id == .manual ? "Show Endpoint" : "Configure") {
                configure()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

private struct WidgetCard: View {
    let record: WidgetRecord
    let isActive: Bool
    let requiresApproval: Bool
    let publish: () -> Void
    let approveAndPublish: () -> Void
    let hide: () -> Void
    let reload: () -> Void
    let reveal: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(record.manifest.name)
                    .font(.headline)
                Spacer()
                Text(isActive ? "Live" : (requiresApproval ? "Review" : "Direct"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isActive ? .green : (requiresApproval ? .orange : .secondary))
            }

            Text(record.manifest.summary.isEmpty ? "Agent-created desktop widget." : record.manifest.summary)
                .foregroundStyle(.secondary)

            if record.manifest.requestedPermissions.isEmpty {
                Text("No permissions requested")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(record.manifest.requestedPermissions.map { $0.id.rawValue }.sorted().joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button(requiresApproval ? "Publish" : "Direct Publish", action: publish)
                    .buttonStyle(.borderedProminent)
                if requiresApproval {
                    Button("Approve", action: approveAndPublish)
                        .buttonStyle(.bordered)
                }
                Button("Hide", action: hide)
                    .buttonStyle(.bordered)
                Button("Reload", action: reload)
                    .buttonStyle(.bordered)
                Button("Reveal", action: reveal)
                    .buttonStyle(.bordered)
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

private func header(title: String, subtitle: String) -> some View {
    VStack(alignment: .leading, spacing: 8) {
        Text(title)
            .font(.system(size: 34, weight: .semibold, design: .rounded))
        Text(subtitle)
            .font(.title3)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
