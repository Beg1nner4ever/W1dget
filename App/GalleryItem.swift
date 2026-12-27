import Foundation
import W1dgetKit

/// A ready-made widget from the repo's `Gallery/` folder, which the app bundles as it is.
/// `Gallery/catalog.json` holds the order, the categories and the words.
struct GalleryItem: Identifiable, Hashable {
    private struct Entry: Decodable {
        var id, category, blurb: String
        var size: WidgetFamilyKind
        var prompt: String
        var sample: [String: JSONValue]?
    }

    let id: String
    let category: String
    let blurb: String
    /// The size that shows it best.
    let size: WidgetFamilyKind
    /// What someone could have asked an agent to get this widget.
    let prompt: String
    /// Stand-in values for data that comes from the Mac.
    let sample: [String: JSONValue]
    let spec: WidgetSpec

    static let all: [GalleryItem] = {
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("Gallery"),
              let entries = try? JSONDecoder().decode([Entry].self, from: Data(contentsOf: folder.appendingPathComponent("catalog.json")))
        else {
            assertionFailure("Gallery/catalog.json is missing or invalid")
            return []
        }
        return entries.compactMap { entry in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("\(entry.id).json")),
                  let spec = try? JSONDecoder().decode(WidgetSpec.self, from: data) else {
                assertionFailure("Gallery/\(entry.id).json is missing or invalid")
                return nil
            }
            return GalleryItem(id: entry.id, category: entry.category, blurb: entry.blurb, size: entry.size, prompt: entry.prompt, sample: entry.sample ?? [:], spec: spec)
        }
    }()

    static let categories: [String] = all.reduce(into: []) { if !$0.contains($1.category) { $0.append($1.category) } }
}
