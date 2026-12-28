import SwiftUI
import W1dgetKit

/// macOS lets only the user put a widget on the desktop. This shows how, with the names they will see.
struct PlaceSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let document: WidgetDocument

    /// The name in macOS's own list: "Weather · Tokyo" for one of several sets of options.
    private var name: String { (model.selection == document.id ? model.selectedInstance : nil)?.displayName ?? document.spec.name }
    private var size: WidgetFamilyKind {
        let families = document.spec.supportedFamilies
        return ShownSize.of(document, families: families.isEmpty ? WidgetFamilyKind.allCases : families)
    }
    private var kind: String { document.spec.effectiveLiveSeconds == nil ? "W1dget" : "W1dget Live" }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("Put “\(name)” on your desktop").font(Theme.title).lineLimit(2)
            PlaceSteps(name: name, kind: kind, size: size)
            HStack {
                Text("You can close W1dget. Your widgets keep updating.").foregroundStyle(Theme.secondary)
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.soft(.main)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 700)
        .background(Theme.canvas)
        .foregroundStyle(Theme.text)
        .font(Theme.body)
    }
}

/// The three things to do on the desktop, drawn.
struct PlaceSteps: View {
    /// Nil when no widget in particular is meant.
    let name: String?
    /// "W1dget" or "W1dget Live", as macOS lists them.
    let kind: String
    let size: WidgetFamilyKind

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            step(1, "Right-click your desktop and choose Edit Widgets.") {
                menu(["New Folder", "Change Wallpaper…", "Edit Widgets…"], highlighted: 2)
            }
            step(2, "Find \(kind) in the list and drag the \(size.displayName.lowercased()) size onto the desktop.") {
                HStack(spacing: 8) {
                    Pocket(width: 30).padding(8).background(Theme.spruce, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    Image(systemName: "arrow.right").foregroundStyle(Theme.secondary)
                    RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [5, 4])).frame(width: size == .small ? 46 : 74, height: size == .small ? 46 : size == .medium ? 35 : size == .large ? 78 : 40)
                }
            }
            step(3, "If it shows another widget, right-click it, choose Edit “\(kind)” and pick \(name.map { "“\($0)”" } ?? "the one you want").") {
                menu(["Edit “\(kind)”", "Remove Widget"], highlighted: 0)
            }
        }
    }

    private func step<Picture: View>(_ number: Int, _ text: String, @ViewBuilder picture: () -> Picture) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            picture()
                .frame(maxWidth: .infinity).frame(height: 118)
                .background(Theme.sidebar, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(number)").font(Theme.group).foregroundStyle(Theme.accent)
                Text(text).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func menu(_ items: [String], highlighted: Int) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(items.indices, id: \.self) { index in
                Text(items[index]).font(.system(size: 11)).lineLimit(1)
                    .foregroundStyle(index == highlighted ? Theme.onAccent : Theme.text)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .frame(width: 142, alignment: .leading)
                    .background(index == highlighted ? Theme.accent : .clear, in: RoundedRectangle(cornerRadius: 5))
            }
        }
        .padding(4)
        .background(Theme.field, in: RoundedRectangle(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.line) }
    }
}
