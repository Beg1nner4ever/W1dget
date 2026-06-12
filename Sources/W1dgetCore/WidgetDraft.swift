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

public struct WidgetSize: Codable, Equatable, Sendable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

public struct WidgetPosition: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct WidgetPermissionRequest: Codable, Equatable, Identifiable, Sendable {
    public var id: WidgetPermissionKind
    public var reason: String

    public init(id: WidgetPermissionKind, reason: String) {
        self.id = id
        self.reason = reason
    }
}

public struct WidgetDataSource: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var kind: String
    public var endpoint: String?
    public var refreshSeconds: Int?

    public init(id: String, kind: String, endpoint: String? = nil, refreshSeconds: Int? = nil) {
        self.id = id
        self.kind = kind
        self.endpoint = endpoint
        self.refreshSeconds = refreshSeconds
    }
}

public struct WidgetManifest: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var summary: String
    public var version: String
    public var entry: String
    public var size: WidgetSize
    public var requestedPermissions: [WidgetPermissionRequest]
    public var dataSources: [WidgetDataSource]
    public var refreshSeconds: Int?

    public init(
        id: String,
        name: String,
        summary: String = "",
        version: String = "0.1.0",
        entry: String = "index.html",
        size: WidgetSize = WidgetSize(width: 340, height: 240),
        requestedPermissions: [WidgetPermissionRequest] = [],
        dataSources: [WidgetDataSource] = [],
        refreshSeconds: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.version = version
        self.entry = entry
        self.size = size
        self.requestedPermissions = requestedPermissions
        self.dataSources = dataSources
        self.refreshSeconds = refreshSeconds
    }

    public var requestedPermissionKinds: Set<WidgetPermissionKind> {
        Set(requestedPermissions.map(\.id))
    }
}

public struct WidgetRuntimeState: Codable, Equatable, Sendable {
    public var isPublished: Bool
    public var isVisible: Bool
    public var position: WidgetPosition?
    public var size: WidgetSize?
    public var screenID: String?
    public var lastUpdated: Date?

    public init(
        isPublished: Bool = false,
        isVisible: Bool = false,
        position: WidgetPosition? = nil,
        size: WidgetSize? = nil,
        screenID: String? = nil,
        lastUpdated: Date? = nil
    ) {
        self.isPublished = isPublished
        self.isVisible = isVisible
        self.position = position
        self.size = size
        self.screenID = screenID
        self.lastUpdated = lastUpdated
    }
}

public struct WidgetRecord: Identifiable, Equatable, Sendable {
    public var id: String { manifest.id }
    public var manifest: WidgetManifest
    public var state: WidgetRuntimeState
    public var bundleURL: URL
    public var manifestURL: URL
    public var stateURL: URL
    public var entryURL: URL

    public init(
        manifest: WidgetManifest,
        state: WidgetRuntimeState,
        bundleURL: URL,
        manifestURL: URL,
        stateURL: URL,
        entryURL: URL
    ) {
        self.manifest = manifest
        self.state = state
        self.bundleURL = bundleURL
        self.manifestURL = manifestURL
        self.stateURL = stateURL
        self.entryURL = entryURL
    }
}
