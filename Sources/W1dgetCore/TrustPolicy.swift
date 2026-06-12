import Foundation

public enum PublishingLane: String, CaseIterable, Identifiable, Codable, Sendable {
    case draftOnly
    case directSafeWidgets
    case directApprovedPermissions
    case askBeforeNewPowers

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .draftOnly:
            "Draft only"
        case .directSafeWidgets:
            "Direct publish safe widgets"
        case .directApprovedPermissions:
            "Direct publish approved permissions"
        case .askBeforeNewPowers:
            "Ask before new powers"
        }
    }
}

public enum WidgetPermissionKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case location
    case networkDomain
    case connector
    case files
    case shell
    case backgroundRefresh
    case outsideWorldAction

    public var id: String { rawValue }
}

public struct TrustPolicy: Equatable, Codable, Sendable {
    public var lane: PublishingLane
    public var approvedPermissions: Set<WidgetPermissionKind>

    public init(
        lane: PublishingLane = .directSafeWidgets,
        approvedPermissions: Set<WidgetPermissionKind> = []
    ) {
        self.lane = lane
        self.approvedPermissions = approvedPermissions
    }

    public func requiresApproval(for requestedPermissions: Set<WidgetPermissionKind>) -> Bool {
        switch lane {
        case .draftOnly:
            return true
        case .directSafeWidgets:
            return !requestedPermissions.isEmpty
        case .directApprovedPermissions:
            return !requestedPermissions.isSubset(of: approvedPermissions)
        case .askBeforeNewPowers:
            return !requestedPermissions.isSubset(of: approvedPermissions)
        }
    }
}
