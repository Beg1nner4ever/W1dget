import AppKit
import SwiftUI
import Testing
@testable import W1dgetKit

@Suite struct DesktopSizeTests {
    /// Draws `view` at one pixel per point.
    @MainActor private func bitmap(_ view: some View) throws -> NSBitmapImageRep {
        let renderer = ImageRenderer(content: view.environment(\.isRasterizing, true))
        return NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
    }

    @MainActor @Test(arguments: WidgetFamilyKind.allCases)
    func contentKeepsTheSameMarginOnEverySide(_ family: WidgetFamilyKind) throws {
        let fill = Node(id: "r", kind: .shape, color: "#FF0000", shape: .rectangle)
        let layout = Layout(family: family, root: "r", nodes: [fill])
        let size = family.previewSize
        let picture = try bitmap(FittedContent(layout: layout, family: family, context: .empty).frame(width: size.width, height: size.height))
        func isDrawn(_ x: Int, _ y: Int) -> Bool { (picture.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 }
        let midX = Int(size.width) / 2, midY = Int(size.height) / 2
        let columns = (0..<Int(size.width)).filter { isDrawn($0, midY) }, rows = (0..<Int(size.height)).filter { isDrawn(midX, $0) }
        for edge in [columns.first!, rows.first!, Int(size.width) - 1 - columns.last!, Int(size.height) - 1 - rows.last!] {
            #expect(abs(edge - 16) <= 1, "\(family.rawValue): margin \(edge)")
        }
    }

    /// Widgets made before 0.4.4 were designed for these areas.
    @Test func olderDesignsStillFit() {
        for (family, width, height) in [(WidgetFamilyKind.small, 138.0, 138.0), (.medium, 332, 138), (.large, 332, 350), (.extraLarge, 728, 350)] {
            #expect(family.designArea.width >= width && family.designArea.height >= height)
        }
    }

    @MainActor @Test func fillsBehindTextTurnFaintInOneColor() throws {
        let nodes = [
            Node(id: "r", kind: .zstack, children: ["tile", "word"]),
            Node(id: "tile", kind: .shape, color: "#FF0000", shape: .rectangle, width: 100, height: 100),
            Node(id: "word", kind: .text, text: "A"),
        ]
        func alpha(_ nodes: [Node], flat: Bool) throws -> CGFloat {
            let view = SpecContentView(layout: Layout(family: .small, root: "r", nodes: nodes), context: .empty)
                .frame(width: 100, height: 100).environment(\.isFlattened, flat)
            return try #require(try bitmap(view).colorAt(x: 5, y: 5)).alphaComponent
        }
        #expect(try alpha(nodes, flat: false) > 0.95)
        #expect(try alpha(nodes, flat: true) < 0.4)
        // A picture without words keeps its full strength.
        var art = nodes
        art[0].children = ["tile"]
        #expect(try alpha(art, flat: true) > 0.95)
    }
}
