import Foundation

public enum WidgetStoreError: Error, LocalizedError, Sendable {
    case missingManifest(URL)
    case missingEntry(URL)
    case invalidIdentifier(String)
    case widgetNotFound(String)
    case permissionDenied(widgetID: String, missing: [WidgetPermissionKind])

    public var errorDescription: String? {
        switch self {
        case .missingManifest(let url):
            "Missing manifest at \(url.path)"
        case .missingEntry(let url):
            "Missing entry file at \(url.path)"
        case .invalidIdentifier(let value):
            "Invalid widget id '\(value)'. Use lowercase letters, numbers, and hyphens."
        case .widgetNotFound(let id):
            "No widget found with id '\(id)'."
        case .permissionDenied(let widgetID, let missing):
            "Widget '\(widgetID)' needs approval before publishing: \(missing.map(\.rawValue).sorted().joined(separator: ", "))."
        }
    }
}

public struct W1dgetPaths: Sendable {
    public let rootDirectory: URL
    public let widgetsDirectory: URL
    public let inboxDirectory: URL
    public let snapshotsDirectory: URL

    public init(rootDirectory: URL? = nil) throws {
        let fileManager = FileManager.default
        let base = try rootDirectory ?? fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("W1dget", isDirectory: true)

        self.rootDirectory = base
        self.widgetsDirectory = base.appendingPathComponent("widgets", isDirectory: true)
        self.inboxDirectory = base.appendingPathComponent("inbox", isDirectory: true)
        self.snapshotsDirectory = base.appendingPathComponent("snapshots", isDirectory: true)

        try fileManager.createDirectory(at: widgetsDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: inboxDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: snapshotsDirectory, withIntermediateDirectories: true)
    }
}

public final class WidgetStore: @unchecked Sendable {
    public let paths: W1dgetPaths

    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(paths: W1dgetPaths, fileManager: FileManager = .default) {
        self.paths = paths
        self.fileManager = fileManager
        self.encoder = JSONEncoder()
        self.encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        self.encoder.dateEncodingStrategy = .iso8601
        self.decoder = JSONDecoder()
        self.decoder.dateDecodingStrategy = .iso8601
    }

    public func loadWidgets() throws -> [WidgetRecord] {
        let urls = try fileManager.contentsOfDirectory(
            at: paths.widgetsDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        .filter { $0.pathExtension == "w1dget" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }

        return urls.compactMap { try? loadWidget(at: $0) }
    }

    public func loadWidget(id: String) throws -> WidgetRecord {
        try validateIdentifier(id)
        let bundleURL = paths.widgetsDirectory.appendingPathComponent("\(id).w1dget", isDirectory: true)
        guard fileManager.fileExists(atPath: bundleURL.path) else {
            throw WidgetStoreError.widgetNotFound(id)
        }
        return try loadWidget(at: bundleURL)
    }

    public func createWidget(
        id: String,
        name: String,
        html: String? = nil,
        css: String? = nil,
        summary: String = "",
        requestedPermissions: [WidgetPermissionRequest] = []
    ) throws -> WidgetRecord {
        try validateIdentifier(id)

        let bundleURL = paths.widgetsDirectory.appendingPathComponent("\(id).w1dget", isDirectory: true)
        try fileManager.createDirectory(at: bundleURL, withIntermediateDirectories: true)

        let manifest = WidgetManifest(
            id: id,
            name: name,
            summary: summary,
            requestedPermissions: requestedPermissions
        )
        let state = WidgetRuntimeState()

        try saveManifest(manifest, to: bundleURL.appendingPathComponent("manifest.json"))
        try saveState(state, to: bundleURL.appendingPathComponent("state.json"))
        try (html ?? Self.defaultHTML(title: name)).write(
            to: bundleURL.appendingPathComponent("index.html"),
            atomically: true,
            encoding: .utf8
        )
        try (css ?? Self.defaultCSS).write(
            to: bundleURL.appendingPathComponent("style.css"),
            atomically: true,
            encoding: .utf8
        )

        return try loadWidget(at: bundleURL)
    }

    public func publish(id: String, trustPolicy: TrustPolicy, force: Bool = false) throws -> WidgetRecord {
        var record = try loadWidget(id: id)
        if !force {
            let requested = record.manifest.requestedPermissionKinds
            if trustPolicy.requiresApproval(for: requested) {
                let missing = requested.subtracting(trustPolicy.approvedPermissions)
                throw WidgetStoreError.permissionDenied(widgetID: id, missing: Array(missing.isEmpty ? requested : missing))
            }
        }

        record.state.isPublished = true
        record.state.isVisible = true
        record.state.lastUpdated = Date()
        try saveState(record.state, to: record.stateURL)
        return try loadWidget(id: id)
    }

    public func hide(id: String) throws -> WidgetRecord {
        var record = try loadWidget(id: id)
        record.state.isVisible = false
        try saveState(record.state, to: record.stateURL)
        return try loadWidget(id: id)
    }

    public func delete(id: String) throws {
        let record = try loadWidget(id: id)
        try fileManager.removeItem(at: record.bundleURL)
    }

    public func updateState(id: String, mutate: (inout WidgetRuntimeState) -> Void) throws -> WidgetRecord {
        var record = try loadWidget(id: id)
        mutate(&record.state)
        record.state.lastUpdated = Date()
        try saveState(record.state, to: record.stateURL)
        return try loadWidget(id: id)
    }

    public func updateWidgetFiles(id: String, html: String?, css: String?) throws -> WidgetRecord {
        let record = try loadWidget(id: id)
        if let html {
            try html.write(to: record.bundleURL.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        }
        if let css {
            try css.write(to: record.bundleURL.appendingPathComponent("style.css"), atomically: true, encoding: .utf8)
        }
        return try loadWidget(id: id)
    }

    public func installExamples(from examplesDirectory: URL) throws {
        guard fileManager.fileExists(atPath: examplesDirectory.path) else {
            return
        }

        let examples = try fileManager.contentsOfDirectory(
            at: examplesDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        .filter { $0.pathExtension == "w1dget" }

        for sourceURL in examples {
            let destinationURL = paths.widgetsDirectory.appendingPathComponent(sourceURL.lastPathComponent, isDirectory: true)
            guard !fileManager.fileExists(atPath: destinationURL.path) else {
                continue
            }
            try fileManager.copyItem(at: sourceURL, to: destinationURL)
        }
    }

    public func validateIdentifier(_ id: String) throws {
        let pattern = #"^[a-z0-9][a-z0-9-]{1,62}[a-z0-9]$"#
        if id.range(of: pattern, options: .regularExpression) == nil {
            throw WidgetStoreError.invalidIdentifier(id)
        }
    }

    private func loadWidget(at bundleURL: URL) throws -> WidgetRecord {
        let manifestURL = bundleURL.appendingPathComponent("manifest.json")
        guard fileManager.fileExists(atPath: manifestURL.path) else {
            throw WidgetStoreError.missingManifest(manifestURL)
        }

        let manifest = try decoder.decode(WidgetManifest.self, from: Data(contentsOf: manifestURL))
        let stateURL = bundleURL.appendingPathComponent("state.json")
        let state: WidgetRuntimeState
        if fileManager.fileExists(atPath: stateURL.path) {
            state = try decoder.decode(WidgetRuntimeState.self, from: Data(contentsOf: stateURL))
        } else {
            state = WidgetRuntimeState()
            try saveState(state, to: stateURL)
        }

        let entryURL = bundleURL.appendingPathComponent(manifest.entry)
        guard fileManager.fileExists(atPath: entryURL.path) else {
            throw WidgetStoreError.missingEntry(entryURL)
        }

        return WidgetRecord(
            manifest: manifest,
            state: state,
            bundleURL: bundleURL,
            manifestURL: manifestURL,
            stateURL: stateURL,
            entryURL: entryURL
        )
    }

    private func saveManifest(_ manifest: WidgetManifest, to url: URL) throws {
        try encoder.encode(manifest).write(to: url, options: [.atomic])
    }

    private func saveState(_ state: WidgetRuntimeState, to url: URL) throws {
        try encoder.encode(state).write(to: url, options: [.atomic])
    }

    private static func defaultHTML(title: String) -> String {
        """
        <!doctype html>
        <html>
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <link rel="stylesheet" href="./style.css">
        </head>
        <body>
          <main class="widget">
            <p class="label">W1dget</p>
            <h1>\(title)</h1>
            <p>Created by an agent. Edit this bundle to change the widget.</p>
          </main>
        </body>
        </html>
        """
    }

    private static let defaultCSS = """
    * { box-sizing: border-box; }
    html, body {
      width: 100%;
      height: 100%;
      margin: 0;
      overflow: hidden;
      background: transparent;
      color: #f8fafc;
      font: 14px -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
    }
    .widget {
      width: 100vw;
      height: 100vh;
      padding: 24px;
      border: 1px solid rgba(255,255,255,.18);
      border-radius: 24px;
      background: linear-gradient(145deg, rgba(17,24,39,.92), rgba(3,7,18,.84));
      box-shadow: inset 0 1px 0 rgba(255,255,255,.18), 0 24px 80px rgba(0,0,0,.45);
    }
    .label {
      margin: 0 0 12px;
      color: rgba(248,250,252,.58);
      font-size: 11px;
      font-weight: 700;
      letter-spacing: .14em;
      text-transform: uppercase;
    }
    h1 {
      margin: 0 0 10px;
      font-size: 28px;
      line-height: 1.05;
    }
    p {
      margin: 0;
      color: rgba(248,250,252,.72);
      line-height: 1.45;
    }
    """
}
