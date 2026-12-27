import AppKit
import SwiftUI
import W1dgetKit

/// Packs widgets at their real sizes, the way they would sit on a desktop: a small one takes one
/// track, a medium one two, a large one two by two rows. Order is kept; a gap a widget doesn't
/// fit in is used by the next one that does.
struct WidgetGrid: SwiftUI.Layout {
    static let track: CGFloat = 170
    static let gap: CGFloat = 24
    /// Room under each widget for its caption, and the space to the next row.
    static let caption: CGFloat = 30
    private static let rowPitch = track + caption + 22

    struct Family: LayoutValueKey { static let defaultValue = WidgetFamilyKind.small }

    static func span(_ family: WidgetFamilyKind) -> (columns: Int, rows: Int) {
        switch family { case .small: (1, 1); case .medium: (2, 1); case .large: (2, 2); case .extraLarge: (4, 2) }
    }

    private func columns(_ width: CGFloat?) -> Int {
        guard let width, width.isFinite else { return 4 }
        return max(2, Int((width + Self.gap) / (Self.track + Self.gap)))
    }

    /// Each view's first free cell.
    private func cells(_ subviews: Subviews, columns: Int) -> (cells: [(column: Int, row: Int)], rows: Int) {
        var taken = Set<Int>(), out: [(column: Int, row: Int)] = [], rows = 0
        for view in subviews {
            let span = Self.span(view[Family.self]), wide = min(span.columns, columns)
            var row = 0
            search: while true {
                for column in 0...(columns - wide) {
                    let needed = (row..<row + span.rows).flatMap { r in (column..<column + wide).map { r * columns + $0 } }
                    if taken.isDisjoint(with: needed) {
                        taken.formUnion(needed)
                        out.append((column, row))
                        rows = max(rows, row + span.rows)
                        break search
                    }
                }
                row += 1
            }
        }
        return (out, rows)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let columns = columns(proposal.width)
        let rows = cells(subviews, columns: columns).rows
        return CGSize(width: CGFloat(columns) * (Self.track + Self.gap) - Self.gap, height: max(0, CGFloat(rows) * Self.rowPitch - 22))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, cell) in zip(subviews, cells(subviews, columns: columns(bounds.width)).cells) {
            view.place(at: CGPoint(x: bounds.minX + CGFloat(cell.column) * (Self.track + Self.gap), y: bounds.minY + CGFloat(cell.row) * Self.rowPitch),
                       proposal: .unspecified)
        }
    }
}

/// A scrolling page exactly as wide as the tracks that fit, so everything on it lines up with the
/// widgets.
struct GridPage<Content: View>: View {
    var spacing: CGFloat = 24
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { geo in
            let pitch = WidgetGrid.track + WidgetGrid.gap
            let columns = min(5, max(2, Int((geo.size.width - 48 + WidgetGrid.gap) / pitch)))
            ScrollView {
                VStack(alignment: .leading, spacing: spacing) { content }
                    .frame(width: CGFloat(columns) * pitch - WidgetGrid.gap, alignment: .leading)
                    .environment(\.gridColumns, columns)
                    .padding(.vertical, 24)
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

/// The label of a menu, with the arrow that says it is one.
struct MenuLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        HStack(spacing: 5) {
            Text(text)
            Image(systemName: "chevron.down").imageScale(.small).fontWeight(.semibold).opacity(0.7).accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }
}

extension EnvironmentValues {
    @Entry var gridColumns = 4
}

/// A widget drawn at its real size with its name below, like on the desktop.
struct WidgetTile<Caption: View>: View {
    let output: ScriptEngine.Output?
    let spec: WidgetSpec
    let family: WidgetFamilyKind
    /// What VoiceOver adds to the name, such as that it needs permission.
    var status = ""
    let action: () -> Void
    @ViewBuilder let caption: Caption
    @State private var hovered = false
    @Environment(\.gridColumns) private var columns

    var body: some View {
        // Extra large needs four tracks, and a small window has fewer.
        let real = family.previewSize
        let room = CGFloat(min(columns, 4)) * (WidgetGrid.track + WidgetGrid.gap) - WidgetGrid.gap
        let scale = min(1, room / real.width)
        let full = CGSize(width: real.width * scale, height: real.height * scale)
        Button(action: action) {
            VStack(spacing: 9) {
                Group {
                    if let output {
                        WidgetPicture(spec: output.spec, family: family, context: output.context).allowsHitTesting(false).scaleEffect(scale)
                    } else {
                        RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Theme.text.opacity(0.05))
                    }
                }
                .frame(width: full.width, height: full.height)
                // A dark widget on the dark page still needs an edge.
                .overlay { RoundedRectangle(cornerRadius: 22 * scale, style: .continuous).strokeBorder(.primary.opacity(0.09)) }
                .shadow(color: .black.opacity(hovered ? 0.22 : 0.1), radius: hovered ? 14 : 5, y: hovered ? 6 : 2)
                .offset(y: hovered ? -2 : 0)
                .animation(.easeOut(duration: 0.15), value: hovered)
                caption.font(Theme.body).foregroundStyle(Theme.text).lineLimit(1).frame(maxWidth: full.width)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(spec.name)
        .accessibilityValue(status)
        .accessibilityHint(spec.summary)
        .layoutValue(key: WidgetGrid.Family.self, value: family)
    }
}

/// The size each widget was last looked at in, which is also how the overview shows it.
enum ShownSize {
    static func of(_ doc: WidgetDocument, families: [WidgetFamilyKind]) -> WidgetFamilyKind {
        if let saved = UserDefaults.standard.string(forKey: "size.\(doc.id)").flatMap(WidgetFamilyKind.init), families.contains(saved) { return saved }
        return families.contains(.medium) ? .medium : families.first ?? .medium
    }

    static func set(_ family: WidgetFamilyKind, for id: UUID) { UserDefaults.standard.set(family.rawValue, forKey: "size.\(id)") }
}

struct RenderKey: Hashable {
    var spec: WidgetSpec
    var revision: Int
    var variant: WidgetVariant?
}

/// The kit's preview, with links that look like the desktop's: plain, not like Mac buttons.
struct WidgetPicture: View {
    let spec: WidgetSpec
    let family: WidgetFamilyKind
    let context: DataContext

    var body: some View {
        SpecPreview(spec: spec, family: family, context: context)
            // The desktop follows the Mac, whatever look the app itself has.
            .environment(\.colorScheme, SystemLook.shared.isDark ? .dark : .light)
            .environment(\.specLinkButton, SpecLinkButtonMaker { url, label in
                AnyView(Button { NSWorkspace.shared.open(url) } label: { label }.buttonStyle(.plain))
            })
    }
}
