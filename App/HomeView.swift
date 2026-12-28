import SwiftUI
import UniformTypeIdentifiers
import W1dgetKit

/// The composer, then every widget as it looks on the desktop.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("sortByName") private var sortByName = false

    private var shown: [WidgetDocument] {
        let query = model.search.trimmingCharacters(in: .whitespaces)
        let found = query.isEmpty ? model.documents : model.documents.filter {
            $0.spec.name.localizedCaseInsensitiveContains(query) || $0.spec.summary.localizedCaseInsensitiveContains(query)
        }
        let sorted = sortByName ? found.sorted { $0.spec.name.localizedCaseInsensitiveCompare($1.spec.name) == .orderedAscending } : found
        return sorted.filter(model.isFavorite) + sorted.filter { !model.isFavorite($0) }
    }

    var body: some View {
        GridPage {
                if model.search.isEmpty {
                    ComposerView()
                    AppSuggestion()
                    ForEach(model.maker.jobs.filter { !$0.isChange }.reversed()) { JobRow(job: $0) }
                }
                if model.documents.isEmpty, !model.search.isEmpty {
                    VStack(spacing: 10) {
                        Text("You have no widgets yet").font(Theme.group)
                        Button("Ask for it instead") { model.askInstead() }.buttonStyle(.soft(.main))
                        Button("Clear search") { model.search = "" }.buttonStyle(.plainLink)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 40)
                } else if model.documents.isEmpty {
                    Starters()
                } else {
                    HStack {
                        Menu {
                            Picker("Sort", selection: $sortByName) {
                                Text("Recently edited").tag(false)
                                Text("By name").tag(true)
                            }
                            .pickerStyle(.inline).labelsHidden()
                        } label: { MenuLabel(sortByName ? "By name" : "Recently edited") }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).font(Theme.section).fixedSize()
                        Spacer()
                    }
                    if shown.isEmpty {
                        VStack(spacing: 10) {
                            Text("No widgets found").font(Theme.group)
                            Button("Clear search") { model.search = "" }.buttonStyle(.plainLink)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 40)
                    }
                    WidgetGrid { ForEach(shown) { HomeTile(document: $0) } }
                    if model.documents.count < 4, model.search.isEmpty { Starters().padding(.top, 8) }
                }
        }
        .dropDestination(for: URL.self) { urls, _ in
            urls.forEach(model.openFile)
            return !urls.isEmpty
        }
    }
}

struct HomeTile: View {
    @Environment(AppModel.self) private var model
    @DeveloperMode private var developer
    let document: WidgetDocument
    @State private var shown: Pictures.Shown?

    var body: some View {
        let family = ShownSize.of(document, families: document.spec.supportedFamilies)
        WidgetTile(shown: shown, spec: document.spec, family: family, status: attention ?? (model.isFavorite(document) ? "favorite" : "")) { model.selection = document.id } caption: {
            if let attention {
                ViewThatFits(in: .horizontal) {
                    Label("\(document.spec.name): \(attention)", systemImage: "exclamationmark.circle.fill")
                    Label(document.spec.name, systemImage: "exclamationmark.circle.fill")
                }
                .foregroundStyle(Theme.warning)
                .help(attention.prefix(1).uppercased() + attention.dropFirst())
            } else if model.isFavorite(document) {
                HStack(spacing: 5) {
                    Image(systemName: "star.fill").imageScale(.small).foregroundStyle(Theme.accent)
                    Text(document.spec.name)
                }
            } else {
                Text(document.spec.name)
            }
        }
        .contextMenu {
            WidgetMenu(document: document)
        }
        .task(id: PictureKey(spec: document.spec, revision: model.revision, family: family, dark: SystemLook.shared.isDark)) {
            await model.picture(of: document, family: family) { shown = $0 }
        }
    }

    /// Healthy widgets need only their name.
    private var attention: String? {
        if !model.pendingCommands(document).isEmpty { return "needs permission" }
        // Half-finished widgets have problems the agent is still fixing.
        if model.maker.jobs.contains(where: { $0.widget == document.id && $0.state == .working }) { return nil }
        guard shown?.hasProblem == true, model.fetching[document.id] == nil else { return nil }
        return "has a problem"
    }
}

/// What can be done with a widget, in its context menu and behind its "more" button.
struct WidgetMenu: View {
    @Environment(AppModel.self) private var model
    @DeveloperMode private var developer
    let document: WidgetDocument

    var body: some View {
        Button("Refresh", systemImage: "arrow.clockwise") { document.instances.forEach { model.fetch($0.id) } }
            .disabled(document.spec.dataSources.isEmpty)
        Button("Put on Desktop…", systemImage: "macwindow.badge.plus") { model.placing = document }
        Button(model.isFavorite(document) ? "Remove from Favorites" : "Add to Favorites", systemImage: model.isFavorite(document) ? "star.slash" : "star") {
            model.toggleFavorite(document)
        }
        Divider()
        Button("Earlier Versions…", systemImage: "clock.arrow.circlepath") { model.history = document }
        Button("Rename…", systemImage: "pencil") { model.pendingRename = document }
        Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicate(document) }
        Button("Save as File…", systemImage: "square.and.arrow.up") { model.share(document) }
        if developer { Button("Copy JSON", systemImage: "curlybraces") { copyToPasteboard(document.spec.prettyJSON) } }
        Divider()
        Button("Delete…", systemImage: "trash", role: .destructive) { model.pendingDeletion = document }
    }
}

/// Nothing here yet: three finished widgets that work right away, without an agent.
struct Starters: View {
    @Environment(AppModel.self) private var model

    private var picks: [GalleryItem] {
        let have = Set(model.documents.map(\.spec.name))
        return Array(GalleryItem.all.filter { !$0.spec.dataSources.contains(where: \.isCommand) && !have.contains($0.spec.name) }.prefix(5))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.documents.isEmpty ? "Or start with one of these" : "Ready to use").font(Theme.section)
                    if model.documents.isEmpty { Text("They work right away. Everything can be changed later.").foregroundStyle(Theme.secondary) }
                }
                Spacer()
                Button("See the gallery") { model.place = .gallery }.buttonStyle(.plainLink)
            }
            WidgetGrid { ForEach(picks) { GalleryTile(item: $0) } }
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
