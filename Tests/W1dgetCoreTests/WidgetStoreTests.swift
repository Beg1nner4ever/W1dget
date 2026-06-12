import Foundation
import Testing
@testable import W1dgetCore

@Test func publishRequiresApprovalForRequestedPermission() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("w1dget-tests-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let store = try WidgetStore(paths: W1dgetPaths(rootDirectory: root))
    let record = try store.createWidget(
        id: "requires-location",
        name: "Requires Location",
        requestedPermissions: [
            WidgetPermissionRequest(id: .location, reason: "Test permission.")
        ]
    )

    #expect(throws: WidgetStoreError.self) {
        _ = try store.publish(id: record.id, trustPolicy: TrustPolicy(lane: .directSafeWidgets))
    }

    let published = try store.publish(
        id: record.id,
        trustPolicy: TrustPolicy(lane: .directApprovedPermissions, approvedPermissions: [.location])
    )
    #expect(published.state.isPublished)
    #expect(published.state.isVisible)
}
