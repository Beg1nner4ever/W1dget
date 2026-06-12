import Foundation
import W1dgetCore

@MainActor
final class WidgetPanelCoordinator {
    private var controllers: [String: WidgetPanelController] = [:]

    var activeWidgetIDs: Set<String> {
        Set(controllers.keys)
    }

    func show(_ record: WidgetBundleRecord) {
        if let controller = controllers[record.id] {
            controller.show()
            controller.reload()
            return
        }

        let controller = WidgetPanelController(record: record, fallbackOffset: controllers.count)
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

    func sync(with records: [WidgetBundleRecord]) {
        let enabledIDs = Set(records.filter(\.manifest.enabled).map(\.id))
        for id in activeWidgetIDs.subtracting(enabledIDs) {
            hide(id: id)
        }

        for record in records where record.manifest.enabled {
            show(record)
        }
    }
}
