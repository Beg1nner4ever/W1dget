import Foundation

public struct WidgetManifest: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var description: String
    public var version: String
    public var entry: String
    public var enabled: Bool
    public var size: WidgetSize
    public var position: WidgetPosition?
    public var refreshSeconds: Int?
    public var permissions: [WidgetPermission]
    public var dataSources: [WidgetDataSource]

    public init(
        id: String,
        name: String,
        description: String = "",
        version: String = "0.1.0",
        entry: String = "index.html",
        enabled: Bool = false,
        size: WidgetSize = WidgetSize(width: 320, height: 220),
        position: WidgetPosition? = nil,
        refreshSeconds: Int? = nil,
        permissions: [WidgetPermission] = [],
        dataSources: [WidgetDataSource] = []
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.version = version
        self.entry = entry
        self.enabled = enabled
        self.size = size
        self.position = position
        self.refreshSeconds = refreshSeconds
        self.permissions = permissions
        self.dataSources = dataSources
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

public struct WidgetPermission: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var reason: String

    public init(id: String, reason: String) {
        self.id = id
        self.reason = reason
    }
}

public struct WidgetDataSource: Codable, Equatable, Sendable, Identifiable {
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

public struct WidgetBundleRecord: Identifiable, Equatable, Sendable {
    public var id: String { manifest.id }
    public var manifest: WidgetManifest
    public var bundleURL: URL
    public var manifestURL: URL
    public var entryURL: URL

    public init(manifest: WidgetManifest, bundleURL: URL, manifestURL: URL, entryURL: URL) {
        self.manifest = manifest
        self.bundleURL = bundleURL
        self.manifestURL = manifestURL
        self.entryURL = entryURL
    }
}
