import Foundation

public struct WidgetDraft: Identifiable, Equatable, Codable, Sendable {
    public var id: String
    public var name: String
    public var summary: String
    public var requestedPermissions: Set<WidgetPermissionKind>

    public init(
        id: String,
        name: String,
        summary: String,
        requestedPermissions: Set<WidgetPermissionKind> = []
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.requestedPermissions = requestedPermissions
    }
}
