import SwiftUI
import W1dgetKit

/// Every widget, drawn with its real data.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""

    private var shown: [WidgetDocument] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return model.documents }
        return model.documents.filter {
            $0.spec.name.localizedCaseInsensitiveContains(query) || $0.spec.summary.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if model.documents.isEmpty {
                    Welcome()
                } else {
                    HStack(spacing: 10) {
                        Kicker("your widgets")
                        Spacer()
                        if model.documents.count > 6 {
                            TextField("Search", text: $search)
                                .textFieldStyle(.plain)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .frame(width: 180)
                                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.small))
                                .overlay(RoundedRectangle(cornerRadius: Theme.small).strokeBorder(Theme.border))
                        }
                        Button("refresh all") { model.fetchAll() }.buttonStyle(.bracket)
                        Button("connect agent") { model.showsConnect = true }.buttonStyle(.bracket(.primary))
                    }
                    if shown.isEmpty {
                        Text("No widget matches “\(search)”.").foregroundStyle(Theme.muted)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 300, maximum: 420), spacing: 18)], spacing: 18) {
                        ForEach(shown) { WidgetCard(document: $0) }
                    }
                }
                Samples()
            }
            .padding(28)
            .frame(maxWidth: 1280, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

struct WidgetCard: View {
    @Environment(AppModel.self) private var model
    let document: WidgetDocument
    @State private var output: ScriptEngine.Output?
    @State private var hovered = false

    var body: some View {
        Button { model.selection = document.id } label: {
            VStack(alignment: .leading, spacing: 0) {
                WidgetStage(output: output, spec: document.spec, height: 172)
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(document.spec.name).font(Theme.font(13, .semibold)).lineLimit(1)
                        freshness.font(Theme.font(11)).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if !model.pendingCommands(document).isEmpty {
                        Tag(text: "needs your ok", color: Theme.warning)
                    } else if hasError {
                        Tag(text: "data problem", color: Theme.danger)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .background(Theme.surface)
            .overlay(alignment: .leading) { Theme.accent.frame(width: 3).opacity(hovered ? 1 : 0) }
            .clipShape(RoundedRectangle(cornerRadius: Theme.medium))
            .overlay(RoundedRectangle(cornerRadius: Theme.medium).strokeBorder(hovered ? Theme.borderStrong : Theme.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .contextMenu {
            Button("Refresh") { model.fetch(document.id) }
            Button("Copy JSON") { copyToPasteboard(document.spec.prettyJSON) }
            Divider()
            Button("Delete…", role: .destructive) { model.pendingDeletion = document }
        }
        .task(id: RenderKey(spec: document.spec, revision: model.revision)) {
            output = await model.render(WidgetInstance(document: document))
        }
        .accessibilityLabel(document.spec.name)
    }

    private var hasError: Bool { !(output?.context.errors.isEmpty ?? true) }

    private var freshness: Text {
        if model.fetching[document.id] != nil { return Text("refreshing") }
        guard !document.spec.dataSources.isEmpty else { return Text("no live data") }
        if !model.pendingCommands(document).isEmpty { return Text("waiting for you") }
        guard let at = output?.context.sourceHealth.values.compactMap(\.lastSuccessAt).max() else { return Text("no data yet") }
        return Text("data from \(at.formatted(.relative(presentation: .named)))")
    }
}

struct RenderKey: Hashable {
    var spec: WidgetSpec
    var revision: Int
    var variant: WidgetVariant?
}

/// A widget shrunk to fit a band of `height`, on a plain backdrop.
struct WidgetStage: View {
    let output: ScriptEngine.Output?
    let spec: WidgetSpec
    let height: CGFloat

    var body: some View {
        let families = (output?.spec ?? spec).supportedFamilies
        let family: WidgetFamilyKind = families.contains(.medium) ? .medium : (families.first ?? .medium)
        let size = family.previewSize
        let scale = min(1, (height - 32) / size.height, 268 / size.width)
        ZStack {
            Theme.raised
            if let output {
                SpecPreview(spec: output.spec, family: family, context: output.context)
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                    .scaleEffect(scale)
                    .frame(width: size.width * scale, height: size.height * scale)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .clipped()
        .accessibilityHidden(true)
    }
}

/// First launch: what this is and the two steps to a widget.
struct Welcome: View {
    @Environment(AppModel.self) private var model
    private let prompts = [
        "Make me a widget with the weather in Paris and an hourly chart",
        "Make a widget that shows my Mac's free memory and disk space",
        "Make a countdown widget to my holiday on 14 February",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Ask for a widget.\nIt shows up on your desktop.").font(Theme.font(32, .bold)).tracking(-0.8)
                Text("Your AI agent designs it, W1dget draws it as a native macOS widget and keeps it up to date. You can close this window: it all runs in the background.")
                    .font(Theme.font(13)).foregroundStyle(Theme.muted).lineSpacing(3).frame(maxWidth: 620, alignment: .leading)
            }
            HStack(spacing: 10) {
                Button("connect your agent") { model.showsConnect = true }.buttonStyle(.bracket(.primary))
                Button("import from WidgetForge") { Task { await model.importFromWidgetForge() } }.buttonStyle(.bracket)
            }
            VStack(alignment: .leading, spacing: 8) {
                Kicker("then ask it something like")
                ForEach(prompts, id: \.self) { CodeBlock(text: $0) }
            }
            .frame(maxWidth: 620)
        }
        .padding(.top, 16)
    }
}

struct Samples: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let missing = SampleWidget.all.filter { sample in !model.documents.contains { $0.spec.name == sample.spec.name } }
        if !missing.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Kicker("ready-made")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300, maximum: 420), spacing: 12)], spacing: 12) {
                    ForEach(missing) { sample in
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(sample.spec.name).font(Theme.font(12, .semibold))
                                Text(sample.blurb).font(Theme.font(11)).foregroundStyle(Theme.muted).lineLimit(2, reservesSpace: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Button("add") { model.add(sample) }
                                .buttonStyle(.bracket)
                                .accessibilityLabel("Add \(sample.spec.name)")
                        }
                        .padding(12)
                        .overlay(RoundedRectangle(cornerRadius: Theme.medium).strokeBorder(Theme.border))
                    }
                }
            }
        }
    }
}

extension WidgetSpec {
    var prettyJSON: String {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? e.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
