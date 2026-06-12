import Foundation
import W1dgetCore

@MainActor
final class WidgetPanelCoordinator {
    private let store: WidgetStore
    private var controllers: [String: WidgetPanelController] = [:]

    init(store: WidgetStore) {
        self.store = store
    }

    var activeWidgetIDs: Set<String> {
        Set(controllers.keys)
    }

    func sync(with records: [WidgetRecord]) {
        let visibleIDs = Set(records.filter { $0.state.isPublished && $0.state.isVisible }.map(\.id))

        for id in activeWidgetIDs.subtracting(visibleIDs) {
            hide(id: id)
        }

        for record in records where record.state.isPublished && record.state.isVisible {
            show(record)
        }
    }

    func show(_ record: WidgetRecord) {
        if let controller = controllers[record.id] {
            controller.update(record: record)
            controller.show()
            return
        }

        let controller = WidgetPanelController(record: record, store: store, fallbackOffset: controllers.count)
        controllers[record.id] = controller
        controller.show()
    }

    func hide(id: String) {
        controllers[id]?.close()
        controllers[id] = nil
    }

    func reload(id: String) {
        controllers[id]?.reload()
    }

    func reloadAll() {
        controllers.values.forEach { $0.reload() }
    }

    func recoverVisibleWindows() {
        controllers.values.forEach { $0.ensureOnVisibleScreen() }
    }
}
