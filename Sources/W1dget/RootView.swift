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
                        AgentCard(integration: integration)
                    }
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
                    subtitle: "This is where agent-created widgets will be reviewed, published, hidden, and repaired."
                )

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 16)], spacing: 16) {
                    ForEach(model.drafts) { draft in
                        DraftCard(draft: draft, requiresApproval: model.trustPolicy.requiresApproval(for: draft.requestedPermissions))
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct AgentCard: View {
    let integration: AgentIntegration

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
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

private struct DraftCard: View {
    let draft: WidgetDraft
    let requiresApproval: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(draft.name)
                    .font(.headline)
                Spacer()
                Text(requiresApproval ? "Review" : "Direct")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(requiresApproval ? .orange : .green)
            }

            Text(draft.summary)
                .foregroundStyle(.secondary)

            if draft.requestedPermissions.isEmpty {
                Text("No permissions requested")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(draft.requestedPermissions.map(\.rawValue).sorted().joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
