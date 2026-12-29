import SwiftUI
import W1dgetKit

/// Shows a widget on the desktop: at once where a W1dget of that size already is, and otherwise
/// with the steps only the user can do.
struct PlaceSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let document: WidgetDocument
    @State private var picked: WidgetFamilyKind?
    /// Whether the desktop has a place that can show it right away; nil while asking macOS.
    @State private var canSwap: Bool?
    @State private var addsAnother = false
    @State private var isDone = false

    private var instance: WidgetInstance { (model.selection == document.id ? model.selectedInstance : nil) ?? WidgetInstance(document: document) }
    private var families: [WidgetFamilyKind] {
        let families = document.spec.supportedFamilies
        return families.isEmpty ? WidgetFamilyKind.allCases : families
    }
    private var size: WidgetFamilyKind { picked ?? ShownSize.of(document, families: families) }
    private var live: Bool { document.spec.effectiveLiveSeconds != nil }
    private var sizeName: String { size.displayName.lowercased() }

    var body: some View {
        let name = instance.displayName
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .firstTextBaseline) {
                Text(isDone ? "“\(name)” is on your desktop" : "Put “\(name)” on your desktop").font(Theme.title).lineLimit(2)
                Spacer(minLength: 16)
                if families.count > 1, !isDone {
                    Picker("Size", selection: Binding(get: { size }, set: { picked = $0 })) {
                        ForEach(families) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
            if isDone {
                Text("To change it, open another widget here and choose Put on desktop.").foregroundStyle(Theme.secondary)
            } else if canSwap == true, !addsAnother {
                swap
            } else if canSwap != nil {
                // Next to one that follows the choice made here, a new one needs its own.
                PlaceSteps(name: addsAnother ? name : nil, kind: live ? "W1dget Live" : "W1dget", size: size)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 80)
            }
            HStack(spacing: 12) {
                Text("You can close W1dget. Your widgets keep updating.").foregroundStyle(Theme.secondary)
                Spacer()
                if canSwap == true, !isDone, !addsAnother {
                    Button("Cancel") { dismiss() }.buttonStyle(.soft).keyboardShortcut(.cancelAction)
                    Button("Show it there") { model.showOnDesktop(instance, family: size); isDone = true }
                        .buttonStyle(.soft(.main)).keyboardShortcut(.defaultAction)
                } else {
                    Button("Done") { dismiss() }.buttonStyle(.soft(.main)).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(28)
        .frame(width: 700)
        .background(Theme.canvas)
        .foregroundStyle(Theme.text)
        .font(Theme.body)
        .task(id: size) {
            canSwap = nil
            addsAnother = false
            let answer = await model.canSwap(size, live: live)
            if Task.isCancelled { return }
            // Nothing on the desktop follows this yet, so the next one dragged there shows this widget.
            if !answer { model.showOnDesktop(instance, family: size) }
            canSwap = answer
        }
    }

    private var swap: some View {
        let now = model.onDesktop(size, live: live)
        return VStack(alignment: .leading, spacing: 10) {
            if now?.id == instance.id {
                Text("It is already there, in the \(sizeName) size.").font(Theme.section)
            } else {
                Text("There is already a \(sizeName) W1dget on your desktop\(now.map { ", showing “\($0.displayName)”" } ?? ""). This one can take its place.")
                    .font(Theme.section).fixedSize(horizontal: false, vertical: true)
            }
            Button("Add another instead") { addsAnother = true }.buttonStyle(.plainLink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What to do on the desktop, drawn.
struct PlaceSteps: View {
    /// The widget to pick in the Edit panel; nil when the new one shows the right widget by itself.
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
            if let name {
                step(3, "Right-click the new one, choose Edit “\(kind)” and pick “\(name)”.") {
                    menu(["Edit “\(kind)”", "Remove Widget"], highlighted: 0)
                }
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
