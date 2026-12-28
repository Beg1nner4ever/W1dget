import SwiftUI
import W1dgetKit

/// Ready-made widgets, drawn live.
struct GalleryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let query = model.search.trimmingCharacters(in: .whitespaces)
        let items = query.isEmpty ? GalleryItem.all : GalleryItem.all.filter {
            "\($0.spec.name) \($0.blurb) \($0.category)".localizedCaseInsensitiveContains(query)
        }
        GridPage(spacing: 34) {
                ForEach(GalleryItem.categories, id: \.self) { category in
                    let here = items.filter { $0.category == category }
                    if !here.isEmpty {
                        VStack(alignment: .leading, spacing: 14) {
                            Text(category).font(Theme.section).accessibilityAddTraits(.isHeader)
                            WidgetGrid { ForEach(here) { GalleryTile(item: $0) } }
                        }
                    }
                }
                if items.isEmpty {
                    VStack(spacing: 10) {
                        Text("Nothing like that in the gallery").font(Theme.group)
                        Button("Ask for it instead") { model.askInstead() }.buttonStyle(.soft(.main))
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 60)
                }
        }
    }
}

struct GalleryTile: View {
    @Environment(AppModel.self) private var model
    let item: GalleryItem
    @State private var shown: Pictures.Shown?
    @State private var isOpen = false

    var body: some View {
        WidgetTile(shown: shown, spec: item.spec, family: item.size) { isOpen = true } caption: { Text(item.spec.name) }
            .task(id: SystemLook.shared.isDark) { await model.picture(of: item) { shown = $0 } }
            .sheet(isPresented: $isOpen) { GallerySheet(item: item).environment(model) }
    }
}

/// A closer look at a ready-made widget before adding it.
struct GallerySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: GalleryItem
    @State private var output: ScriptEngine.Output?
    @State private var family: WidgetFamilyKind?

    var body: some View {
        let spec = output?.spec ?? item.spec
        let size = family ?? item.size
        VStack(spacing: 0) {
            ZStack {
                Theme.sidebar
                if let output {
                    LiveWidget(spec: output.spec, family: size, context: output.context)
                        .shadow(color: .black.opacity(0.16), radius: 12, y: 5)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: 440)
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.spec.name).font(Theme.title)
                    Spacer()
                    Picker("Size", selection: Binding(get: { size }, set: { family = $0 })) {
                        ForEach(spec.supportedFamilies) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                Text(item.spec.summary).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                if item.spec.dataSources.contains(where: \.isCommand) {
                    Label("Shown with made-up numbers. To read the real ones it runs a command on your Mac, which you can allow after adding it.", systemImage: "hand.raised").fixedSize(horizontal: false, vertical: true).foregroundStyle(Theme.secondary)
                } else if !item.spec.parameters.isEmpty {
                    Label("You can change: \(item.spec.parameters.map { $0.label.lowercased() }.formatted(.list(type: .and)))", systemImage: "slider.horizontal.3")
                        .foregroundStyle(Theme.secondary)
                }
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }.buttonStyle(.soft).keyboardShortcut(.cancelAction)
                    Button("Add to my widgets") {
                        dismiss()
                        ShownSize.set(size, for: model.add(item.spec, note: "Added from the gallery").id)
                    }
                    .buttonStyle(.soft(.main)).keyboardShortcut(.defaultAction)
                }
                .padding(.top, 4)
            }
            .padding(24)
        }
        .frame(width: 560)
        .task { output = await model.preview(item) }
        .background(Theme.canvas)
        .font(Theme.body)
        .foregroundStyle(Theme.text)
    }
}
