import AppKit
import Foundation
import W1dgetCore

@MainActor
final class WorkbenchModel: ObservableObject {
    @Published private(set) var records: [WidgetBundleRecord] = []
    @Published var selectedRecordID: String?
    @Published var lastError: String?

    let store: WidgetStore
    let paths: W1dgetPaths

    private let panelCoordinator = WidgetPanelCoordinator()

    init() {
        do {
            let paths = try W1dgetPaths()
            self.paths = paths
            self.store = WidgetStore(paths: paths)
            try store.installExamples(from: Bundle.module.url(forResource: "ExampleWidgets", withExtension: nil)!)
            refresh(syncPanels: true)
        } catch {
            fatalError("Unable to initialize W1dget: \(error.localizedDescription)")
        }
    }

    var selectedRecord: WidgetBundleRecord? {
        records.first { $0.id == selectedRecordID } ?? records.first
    }

    var activeWidgetIDs: Set<String> {
        panelCoordinator.activeWidgetIDs
    }

    func refresh(syncPanels: Bool = false) {
        do {
            records = try store.loadWidgets()
            if selectedRecordID == nil {
                selectedRecordID = records.first?.id
            }
            if syncPanels {
                panelCoordinator.sync(with: records)
            }
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func publish(_ record: WidgetBundleRecord) {
        do {
            let updated = try store.setEnabled(true, id: record.id)
            refresh()
            panelCoordinator.show(updated)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func hide(_ record: WidgetBundleRecord) {
        do {
            _ = try store.setEnabled(false, id: record.id)
            panelCoordinator.hide(id: record.id)
            refresh()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func reload(_ record: WidgetBundleRecord) {
        panelCoordinator.reload(id: record.id)
    }

    func reveal(_ record: WidgetBundleRecord) {
        NSWorkspace.shared.activateFileViewerSelecting([record.bundleURL])
    }

    func openWidgetsFolder() {
        NSWorkspace.shared.open(paths.widgetsDirectory)
    }
}
