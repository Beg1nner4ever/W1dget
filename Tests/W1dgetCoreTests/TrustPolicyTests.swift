import Testing
@testable import W1dgetCore

@Test func directSafeWidgetsAllowsVisualOnlyDrafts() {
    let policy = TrustPolicy(lane: .directSafeWidgets)

    #expect(policy.requiresApproval(for: []) == false)
}

@Test func directSafeWidgetsRequiresApprovalForNewPermissions() {
    let policy = TrustPolicy(lane: .directSafeWidgets)

    #expect(policy.requiresApproval(for: [.location]) == true)
}

@Test func approvedPermissionLaneAllowsKnownPowers() {
    let policy = TrustPolicy(
        lane: .directApprovedPermissions,
        approvedPermissions: [.connector]
    )

    #expect(policy.requiresApproval(for: [.connector]) == false)
    #expect(policy.requiresApproval(for: [.connector, .location]) == true)
}
