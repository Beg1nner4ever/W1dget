import SwiftUI
import W1dgetCore

struct WorkbenchView: View {
    @EnvironmentObject private var model: WorkbenchModel

    var body: some View {
        NavigationSplitView {
            List(selection: $model.selectedRecordID) {
                Section("Widgets") {
                    ForEach(model.records) { record in
                        WidgetRow(record: record, isActive: model.activeWidgetIDs.contains(record.id))
                            .tag(record.id)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 340)
            .safeAreaInset(edge: .bottom) {
                Button {
                    model.openWidgetsFolder()
                } label: {
                    Label("Open Folder", systemImage: "folder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .padding()
            }
        } detail: {
            if let record = model.selectedRecord {
                WidgetDetail(record: record)
            } else {
                ContentUnavailableView("No Widgets", systemImage: "rectangle.dashed", description: Text("Create a .w1dget bundle in the widgets folder."))
            }
        }
        .toolbar {
            ToolbarItemGroup {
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
}

private struct WidgetRow: View {
    let record: WidgetBundleRecord
    let isActive: Bool

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(isActive ? Color.green : Color.secondary.opacity(0.35))
                .frame(width: 9, height: 9)

            VStack(alignment: .leading, spacing: 3) {
                Text(record.manifest.name)
                    .font(.headline)
                Text(record.manifest.id)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct WidgetDetail: View {
    @EnvironmentObject private var model: WorkbenchModel
    let record: WidgetBundleRecord

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                controls
                facts
                permissions
                agentContract
                if let error = model.lastError {
                    Text(error)
                        .foregroundStyle(.red)
                        .font(.callout)
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(record.manifest.name)
                .font(.system(size: 34, weight: .semibold, design: .rounded))
            Text(record.manifest.description.isEmpty ? "Agent-created desktop widget bundle." : record.manifest.description)
                .font(.title3)
                .foregroundStyle(.secondary)
            Text(record.bundleURL.path)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .textSelection(.enabled)
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Button {
                model.publish(record)
            } label: {
                Label("Publish", systemImage: "rectangle.on.rectangle")
            }
            .buttonStyle(.borderedProminent)

            Button {
                model.hide(record)
            } label: {
                Label("Hide", systemImage: "eye.slash")
            }
            .buttonStyle(.bordered)

            Button {
                model.reload(record)
            } label: {
                Label("Reload", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)

            Button {
                model.reveal(record)
            } label: {
                Label("Reveal", systemImage: "magnifyingglass")
            }
            .buttonStyle(.bordered)
        }
    }

    private var facts: some View {
        Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 10) {
            detailRow("Entry", record.manifest.entry)
            detailRow("Size", "\(Int(record.manifest.size.width)) x \(Int(record.manifest.size.height))")
            detailRow("Refresh", record.manifest.refreshSeconds.map { "\($0)s" } ?? "manual")
            detailRow("Enabled", record.manifest.enabled ? "yes" : "no")
        }
        .font(.callout)
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Requested Permissions")
                .font(.headline)

            if record.manifest.permissions.isEmpty {
                Text("None")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(record.manifest.permissions) { permission in
                    HStack(alignment: .top) {
                        Image(systemName: "lock.shield")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(permission.id)
                                .font(.callout.weight(.semibold))
                            Text(permission.reason)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private var agentContract: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Agent Contract")
                .font(.headline)
            Text("An agent can create a folder ending in .w1dget, write manifest.json plus web assets, then ask W1dget to reload. The local MCP server can wrap this file contract later.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
            Text(value)
                .textSelection(.enabled)
        }
    }
}
