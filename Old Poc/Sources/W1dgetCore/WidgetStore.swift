import Foundation

public enum WidgetStoreError: Error, LocalizedError {
    case missingManifest(URL)
    case missingEntry(URL)
    case invalidIdentifier(String)
    case widgetNotFound(String)

    public var errorDescription: String? {
        switch self {
        case .missingManifest(let url):
            return "Missing manifest at \(url.path)"
        case .missingEntry(let url):
            return "Missing entry file at \(url.path)"
        case .invalidIdentifier(let value):
            return "Invalid widget id '\(value)'. Use lowercase letters, numbers, and hyphens."
        case .widgetNotFound(let id):
            return "No widget found with id '\(id)'."
        }
    }
}

public struct W1dgetPaths: Sendable {
    public let rootDirectory: URL
    public let widgetsDirectory: URL
    public let inboxDirectory: URL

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

        try fileManager.createDirectory(at: widgetsDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: inboxDirectory, withIntermediateDirectories: true)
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
        self.decoder = JSONDecoder()
    }

    public func loadWidgets() throws -> [WidgetBundleRecord] {
        let bundleURLs = try fileManager.contentsOfDirectory(
            at: paths.widgetsDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        .filter { $0.pathExtension == "w1dget" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }

        return try bundleURLs.map(loadWidget(at:))
    }

    public func loadWidget(id: String) throws -> WidgetBundleRecord {
        guard let record = try loadWidgets().first(where: { $0.manifest.id == id }) else {
            throw WidgetStoreError.widgetNotFound(id)
        }
        return record
    }

    public func setEnabled(_ enabled: Bool, id: String) throws -> WidgetBundleRecord {
        var record = try loadWidget(id: id)
        record.manifest.enabled = enabled
        try saveManifest(record.manifest, to: record.manifestURL)
        return try loadWidget(id: id)
    }

    public func createWidget(id: String, name: String, description: String = "") throws -> WidgetBundleRecord {
        try validateIdentifier(id)

        let bundleURL = paths.widgetsDirectory.appendingPathComponent("\(id).w1dget", isDirectory: true)
        try fileManager.createDirectory(at: bundleURL, withIntermediateDirectories: true)

        let manifest = WidgetManifest(
            id: id,
            name: name,
            description: description,
            enabled: false,
            size: WidgetSize(width: 340, height: 240),
            permissions: [],
            dataSources: []
        )

        let manifestURL = bundleURL.appendingPathComponent("manifest.json")
        let indexURL = bundleURL.appendingPathComponent("index.html")
        let styleURL = bundleURL.appendingPathComponent("style.css")

        try saveManifest(manifest, to: manifestURL)
        try defaultHTML(title: name).write(to: indexURL, atomically: true, encoding: .utf8)
        try defaultCSS.write(to: styleURL, atomically: true, encoding: .utf8)

        return try loadWidget(at: bundleURL)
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

    private func loadWidget(at bundleURL: URL) throws -> WidgetBundleRecord {
        let manifestURL = bundleURL.appendingPathComponent("manifest.json")
        guard fileManager.fileExists(atPath: manifestURL.path) else {
            throw WidgetStoreError.missingManifest(manifestURL)
        }

        let data = try Data(contentsOf: manifestURL)
        let manifest = try decoder.decode(WidgetManifest.self, from: data)
        let entryURL = bundleURL.appendingPathComponent(manifest.entry)

        guard fileManager.fileExists(atPath: entryURL.path) else {
            throw WidgetStoreError.missingEntry(entryURL)
        }

        return WidgetBundleRecord(
            manifest: manifest,
            bundleURL: bundleURL,
            manifestURL: manifestURL,
            entryURL: entryURL
        )
    }

    private func saveManifest(_ manifest: WidgetManifest, to url: URL) throws {
        let data = try encoder.encode(manifest)
        try data.write(to: url, options: [.atomic])
    }

    private func defaultHTML(title: String) -> String {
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
            <p class="eyebrow">W1dget</p>
            <h1>\(title)</h1>
            <p>Edit this bundle from your agent or editor.</p>
          </main>
        </body>
        </html>
        """
    }

    private var defaultCSS: String {
        """
        * { box-sizing: border-box; }
        html, body {
          width: 100%;
          height: 100%;
          margin: 0;
          overflow: hidden;
          font: 14px -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
          color: white;
          background: transparent;
        }
        .widget {
          width: 100vw;
          height: 100vh;
          padding: 24px;
          border: 1px solid rgba(255,255,255,.18);
          border-radius: 24px;
          background: linear-gradient(145deg, rgba(20,24,32,.86), rgba(9,12,18,.78));
          box-shadow: inset 0 1px 0 rgba(255,255,255,.18), 0 24px 80px rgba(0,0,0,.45);
        }
        .eyebrow {
          margin: 0 0 12px;
          color: rgba(255,255,255,.58);
          font-size: 11px;
          font-weight: 700;
          letter-spacing: .14em;
          text-transform: uppercase;
        }
        h1 {
          margin: 0 0 10px;
          font-size: 26px;
          line-height: 1.05;
        }
        p {
          margin: 0;
          color: rgba(255,255,255,.72);
          line-height: 1.45;
        }
        """
    }
}
