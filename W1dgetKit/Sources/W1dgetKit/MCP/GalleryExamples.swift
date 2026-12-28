import Foundation

/// Read the same files the app presents. Neither the catalog nor any spec stays
/// decoded in the service between calls.
enum GalleryExamples {
    private struct Entry: Decodable {
        let id: String
        let blurb: String
    }

    private static var folder: URL? {
        // The app/service and the CLI in Contents/Helpers, respectively.
        let bundle = Bundle.main
        var roots = [bundle.resourceURL, bundle.executableURL?.deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources")]
        #if SWIFT_PACKAGE && DEBUG
        // swift run / swift test from the source checkout, with any scratch path.
        roots.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent())
        #endif
        return roots.compactMap { $0?.appendingPathComponent("Gallery") }.first {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("catalog.json").path)
        }
    }

    static func read(id: String? = nil) throws -> String {
        guard let folder, let catalog = try? Data(contentsOf: folder.appendingPathComponent("catalog.json")),
              let entries = try? JSONDecoder().decode([Entry].self, from: catalog) else {
            throw WidgetMCPServer.ToolError("Gallery unavailable in this build. Use the design, drawing and scripts topics.")
        }
        guard let id else {
            return (["Call get_design_guide(example=\"id\") for one complete WidgetSpec."] +
                entries.map { "\($0.id) — \($0.blurb)" }).joined(separator: "\n")
        }
        // Never interpret an argument as a path, even in a scoped agent run.
        guard let entry = entries.first(where: { $0.id == id }), !id.contains("/"),
              let data = try? Data(contentsOf: folder.appendingPathComponent(entry.id + ".json")),
              let object = try? JSONSerialization.jsonObject(with: data),
              let compact = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            throw WidgetMCPServer.ToolError("Unknown or unavailable example. Choose from: " + entries.map(\.id).joined(separator: ", "))
        }
        return String(decoding: compact, as: UTF8.self)
    }
}
