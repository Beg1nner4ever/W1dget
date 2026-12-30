import AppIntents
import OSLog
import SwiftUI
import W1dgetKit
import WidgetKit

// MARK: - Configuration: which generated widget this instance shows

/// A widget or one of its variants ("Weather · Kraków"). The id is the widget's or the
/// variant's UUID, so widgets placed before variants existed keep working.
struct WidgetSpecEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Widget"
    static let defaultQuery = WidgetSpecQuery()

    var id: UUID
    var name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    init(_ instance: WidgetInstance) {
        id = instance.id
        name = instance.displayName
    }
}

struct WidgetSpecQuery: EntityQuery {
    func entities(for identifiers: [UUID]) async throws -> [WidgetSpecEntity] {
        let store = SpecStore()
        return identifiers.compactMap { store.instance($0) }.map(WidgetSpecEntity.init)
    }

    func suggestedEntities() async throws -> [WidgetSpecEntity] {
        SpecStore().instances().map(WidgetSpecEntity.init)
    }
}

/// Options for the regular kind: live widgets belong to "W1dget Live", which the app
/// reloads every second, so they're left out here.
struct RegularWidgetOptions: DynamicOptionsProvider {
    func results() async throws -> [WidgetSpecEntity] {
        SpecStore().instances().filter { $0.spec.effectiveLiveSeconds == nil }.map(WidgetSpecEntity.init)
    }
}

struct SelectWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Widget"
    static let description = IntentDescription("Pick one of the widgets you designed in W1dget.")

    @Parameter(title: "Widget", optionsProvider: RegularWidgetOptions())
    var widget: WidgetSpecEntity?

    @Parameter(title: "Refresh", default: .automatic)
    var refresh: RefreshInterval

    static var parameterSummary: some ParameterSummary {
        Summary {
            \.$widget
            \.$refresh
        }
    }
}

/// How often this placed widget refetches its data. `.automatic` uses the spec's `refreshMinutes`.
enum RefreshInterval: String, AppEnum {
    case automatic, min15, min30, hour1, hour3, hour6, hour12, day1

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Refresh Interval"
    static let caseDisplayRepresentations: [RefreshInterval: DisplayRepresentation] = [
        .automatic: "Widget default",
        .min15: "Every 15 minutes",
        .min30: "Every 30 minutes",
        .hour1: "Every hour",
        .hour3: "Every 3 hours",
        .hour6: "Every 6 hours",
        .hour12: "Every 12 hours",
        .day1: "Once a day",
    ]

    /// Minutes for an explicit choice, or nil to fall back to the spec.
    var minutes: Int? {
        switch self {
        case .automatic: nil
        case .min15: 15
        case .min30: 30
        case .hour1: 60
        case .hour3: 180
        case .hour6: 360
        case .hour12: 720
        case .day1: 1440
        }
    }
}

// MARK: - Buttons

/// Runs a `button` node's action when it's clicked on the desktop. WidgetKit then reloads the widget.
struct WidgetActionIntent: AppIntent {
    static let title: LocalizedStringResource = "Widget Button"
    static let isDiscoverable = false

    @Parameter(title: "Widget") var widgetID: String
    @Parameter(title: "Action") var actionJSON: String

    init() {}

    init(widgetID: UUID, action: NodeAction) {
        self.widgetID = widgetID.uuidString
        self.actionJSON = (try? JSONEncoder().encode(action)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    func perform() async throws -> some IntentResult {
        guard let id = UUID(uuidString: widgetID),
              let action = try? JSONDecoder().decode(NodeAction.self, from: Data(actionJSON.utf8))
        else { return .result() }
        SpecStore().perform(action, for: id)
        return .result()
    }
}

/// Opens a `link` node's http(s) URL in the browser when it's clicked on the desktop. It's
/// declared here, not taken from the system's OpenURLIntent, because chronod only runs intents
/// listed in a bundle's App Intents metadata, and OpenURLIntent never made it into ours.
struct OpenLinkIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Link"
    static let isDiscoverable = false

    @Parameter(title: "URL") var url: URL

    init() {}

    init(url: URL) { self.url = url }

    func perform() async throws -> some IntentResult {
        let opened = await MainActor.run { NSWorkspace.shared.open(url) }
        if !opened { log.error("could not open \(url.absoluteString, privacy: .public)") }
        return .result()
    }
}

// MARK: - Timeline

private let log = Logger(subsystem: "W1dget", category: "widget")

struct SpecEntry: TimelineEntry {
    let date: Date
    let document: WidgetDocument?
    let context: DataContext
    /// The widget's or variant's id: buttons change that instance's state.
    var instanceID: UUID?
    /// In the widget gallery: show what W1dget does, not one of the user's widgets.
    var isGalleryPreview = false
    /// Nothing drawn yet, or the Mac is locked.
    var isPlaceholder = false
    /// The widget picked for this place was deleted.
    var isGone = false

    static let gallery = SpecEntry(date: .now, document: nil, context: .empty, isGalleryPreview: true)
    static let placeholder = SpecEntry(date: .now, document: nil, context: .empty, isPlaceholder: true)
}

struct SpecProvider: AppIntentTimelineProvider {
    // Also stands in on the desktop while the Mac is locked, so it mustn't look like the gallery's
    // "pick a widget": that reads as if the choice was lost.
    func placeholder(in context: Context) -> SpecEntry { .placeholder }

    func snapshot(for configuration: SelectWidgetIntent, in context: Context) async -> SpecEntry {
        // The gallery's preview stands for every widget the user can pick, so keep it generic.
        if context.isPreview { return .gallery }
        return await Self.entry(widgetID: configuration.widget?.id, family: .init(context.family))
    }

    func timeline(for configuration: SelectWidgetIntent, in context: Context) async -> Timeline<SpecEntry> {
        let family = WidgetFamilyKind(context.family)
        SpecStore().noteDrawn(family: family, live: false, picked: configuration.widget?.id)
        let entry = await Self.entry(widgetID: configuration.widget?.id, family: family, refreshMinutes: configuration.refresh.minutes)
        log.debug("timeline for \(entry.document?.spec.name ?? "-", privacy: .public)")
        let minutes = configuration.refresh.minutes ?? entry.document?.spec.effectiveRefreshMinutes ?? 60
        let refresh = entry.date.addingTimeInterval(TimeInterval(minutes * 60))
        let ahead = Self.upcoming(of: entry, until: refresh)
        // A clock is drawn at most an hour ahead: come back for more then. Data that is still fresh isn't fetched again.
        let everyMinute = ahead.count > 1 && ahead[1].date.timeIntervalSince(ahead[0].date) <= 60
        return Timeline(entries: [entry] + ahead, policy: .after(everyMinute ? min(refresh, ahead.last!.date.addingTimeInterval(60)) : refresh))
    }

    /// What a script that draws the time will show until the next refresh.
    private static func upcoming(of entry: SpecEntry, until end: Date) -> [SpecEntry] {
        guard let shown = entry.document else { return [] }
        return ScriptEngine.upcoming(shown.spec, context: entry.context, from: entry.date, until: end).map { date, output in
            var document = shown
            document.spec = output.spec
            return SpecEntry(date: date, document: document, context: output.context, instanceID: entry.instanceID)
        }
    }

    /// The entry for the widget with `widgetID`, or for the one chosen in the app for this size
    /// when none was picked in the Edit panel.
    static func entry(widgetID: UUID?, family: WidgetFamilyKind, live: Bool = false, refreshMinutes: Int? = nil) async -> SpecEntry {
        let store = SpecStore()
        // Lets the app notice when this process outlived a rebuild and runs old code.
        if let launched = BuildStamp.launched { store.saveExtensionStatus(ExtensionStatus(executableModified: launched)) }
        let instance = if let widgetID { store.instance(widgetID) } else { store.desktopChoice(family: family, live: live) }
        guard let instance else { return SpecEntry(date: .now, document: nil, context: .empty, isGone: widgetID != nil) }
        let doc = instance.document
        // Cache, state and refresh requests belong to the widget or variant on this desktop slot.
        let id = instance.id

        // Commands and requests with API keys run in the background service; it leaves their latest output for us. A variant
        // has only the ones that read its parameters and shares the others' output.
        var commandResults = store.loadCommandResults(id)
        if instance.isVariant { commandResults = commandResults?.merged(withFallback: store.loadCommandResults(doc.id)) ?? store.loadCommandResults(doc.id) }
        let urlCache = store.loadCache(id)
        let cached = commandResults?.merged(withFallback: urlCache) ?? urlCache
        // Extensions have a tight time budget; keep requests short and fall back to cache.
        let resolver = DataResolver(timeout: 8, notifier: WidgetNotifier.system).owned(by: doc.id, in: store)
        var ctx = cached ?? .empty
        // Clicking a state button reloads the widget too; reuse data that's still fresh then,
        // so the click shows instantly. A refresh button asks for new data explicitly.
        // The two caches age independently, so the oldest data decides: a widget with both
        // command and network sources refetches when either goes stale.
        let maxAge = Double((refreshMinutes ?? doc.spec.effectiveRefreshMinutes) * 60 - 60)
        let oldestFetch = [commandResults?.fetchedAt, urlCache?.fetchedAt].compactMap { $0 }.min()
        let fresh = cached.flatMap { c in
            guard let oldestFetch else { return false }
            return Date().timeIntervalSince(oldestFetch) < maxAge && doc.spec.dataSources.allSatisfy { c.values[$0.id] != nil }
        } ?? false
        let refreshRequested = store.consumeRefreshRequest(id)
        if refreshRequested || !fresh, !doc.spec.dataSources.isEmpty || hasImages(doc.spec) {
            // Leave out what only the service fetches, so it isn't reported here as failing.
            var spec = doc.spec
            spec.dataSources.removeAll(where: \.needsService)
            ctx = await resolver.resolve(spec, storedState: store.loadState(id), parameters: instance.parameterValues)
                .merged(withFallback: cached)
            store.saveCache(ctx, for: id)
        } else if doc.spec.dataSources.contains(where: { $0.isScript }) {
            // Data is fresh; re-run the script sources so a button click's new state shows.
            ctx = await resolver.rerunScripts(doc.spec, context: store.context(ctx, for: instance))
            store.saveCache(ctx, for: id)
        }
        ctx = store.context(ctx, for: instance)
        // A script turns the data into layouts on every refresh.
        guard doc.spec.hasScript else { return SpecEntry(date: .now, document: doc, context: ctx, instanceID: id) }
        let rendered = await resolver.render(doc.spec, context: ctx)
        if let error = rendered.context.errors[ScriptEngine.errorKey] {
            log.error("Script failed for \(doc.spec.name, privacy: .public): \(error, privacy: .public)")
        }
        var shown = doc
        shown.spec = rendered.spec
        return SpecEntry(date: .now, document: shown, context: rendered.context, instanceID: id)
    }

    private static func hasImages(_ spec: WidgetSpec) -> Bool {
        !spec.imageURLTemplates.isEmpty
    }
}

// MARK: - Live widgets

/// Configuration for the live widget kind: only widgets with `liveSeconds` are offered.
struct SelectLiveWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Live Widget"
    static let description = IntentDescription("Pick a W1dget widget that updates every few seconds.")

    @Parameter(title: "Widget", optionsProvider: LiveWidgetOptions())
    var widget: WidgetSpecEntity?
}

struct LiveWidgetOptions: DynamicOptionsProvider {
    func results() async throws -> [WidgetSpecEntity] {
        SpecStore().instances().filter { $0.spec.effectiveLiveSeconds != nil }.map(WidgetSpecEntity.init)
    }
}

/// Reloaded every second or so by the app (`ChronoReloader`) for its live widgets only, so the
/// regular widgets on the desktop don't redraw with them. Without the app it falls back to the
/// spec's refresh interval and shows the last command output.
struct LiveSpecProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SpecEntry { .placeholder }

    func snapshot(for configuration: SelectLiveWidgetIntent, in context: Context) async -> SpecEntry {
        if context.isPreview { return .gallery }
        return await entry(configuration, context)
    }

    func timeline(for configuration: SelectLiveWidgetIntent, in context: Context) async -> Timeline<SpecEntry> {
        SpecStore().noteDrawn(family: .init(context.family), live: true, picked: configuration.widget?.id)
        let entry = await entry(configuration, context)
        log.debug("timeline for \(entry.document?.spec.name ?? "-", privacy: .public) (live)")
        let minutes = entry.document?.spec.effectiveRefreshMinutes ?? 60
        return Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(TimeInterval(minutes * 60))))
    }

    private func entry(_ configuration: SelectLiveWidgetIntent, _ context: Context) async -> SpecEntry {
        await SpecProvider.entry(widgetID: configuration.widget?.id, family: .init(context.family), live: true)
    }
}

// MARK: - View

private extension WidgetFamilyKind {
    init(_ family: WidgetFamily) {
        self = switch family {
        case .systemSmall: .small
        case .systemLarge: .large
        case .systemExtraLarge: .extraLarge
        default: .medium
        }
    }
}

struct SpecWidgetView: View {
    let entry: SpecEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var kind: WidgetFamilyKind { .init(family) }

    var body: some View {
        if entry.isGalleryPreview {
            GalleryPreview(family: kind).padding(WidgetFamilyKind.margin)
                .containerBackground(for: .widget) { GalleryPreview.background }
        } else if entry.isPlaceholder {
            Pocket(width: 44).opacity(0.5).unredacted().containerBackground(.fill.tertiary, for: .widget)
        } else if let doc = entry.document, let layout = doc.spec.layout(for: kind) {
            FittedContent(layout: layout, family: kind, context: entry.context)
                .environment(\.isFlattened, renderingMode != .fullColor)
                .widgetAppearance(doc.spec.appearance)
                .environment(\.specActionButton, SpecActionButtonMaker { action, label in
                    AnyView(Button(intent: WidgetActionIntent(widgetID: entry.instanceID ?? doc.id, action: action)) { label }.buttonStyle(.plain))
                })
                .environment(\.specLinkButton, SpecLinkButtonMaker { url, label in
                    AnyView(Button(intent: OpenLinkIntent(url: url)) { label }.buttonStyle(.plain))
                })
                // A click outside the widget's own buttons opens it in the app.
                .widgetURL(URL(string: "w1dget://widget/\((entry.instanceID ?? doc.id).uuidString)"))
                .containerBackground(for: .widget) { SpecBackgroundView(doc.spec.background, context: entry.context).widgetAppearance(doc.spec.appearance) }
        } else if let doc = entry.document, !entry.context.errors.isEmpty {
            VStack(spacing: 6) {
                Pocket(width: 40)
                Text(doc.spec.name).font(.caption.weight(.semibold)).lineLimit(1)
                Text("Can't be drawn right now. Click to see why.").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(WidgetFamilyKind.margin)
            .widgetURL(URL(string: "w1dget://widget/\((entry.instanceID ?? doc.id).uuidString)"))
            .containerBackground(.fill.tertiary, for: .widget)
        } else {
            VStack(spacing: 6) {
                Pocket(width: 44)
                Text(entry.document != nil ? "This widget has nothing to show"
                    : entry.isGone ? "This widget was deleted. Click to choose another." : "Click to get your first widget.")
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
            .padding(WidgetFamilyKind.margin)
            .widgetURL(URL(string: "w1dget://home"))
            .containerBackground(.fill.tertiary, for: .widget)
        }
    }
}

/// What macOS shows for W1dget in its own list of widgets.
struct GalleryPreview: View {
    let family: WidgetFamilyKind

    static let background = Pocket.spruce

    var body: some View {
        let words = VStack(alignment: family == .medium ? .leading : .center, spacing: 3) {
            Text("Your widgets").font(.system(size: family == .small ? 14 : 18, weight: .semibold))
            Text("Choose which one in W1dget.").font(.system(size: family == .small ? 11 : 13)).opacity(0.85)
        }
        .foregroundStyle(Color(red: 0.89, green: 0.96, blue: 0.93))
        .multilineTextAlignment(family == .medium ? .leading : .center)
        if family == .medium {
            HStack(spacing: 20) { Pocket(width: 104); words }
        } else {
            VStack(spacing: family == .small ? 8 : 22) { Pocket(width: family == .small ? 70 : 170); words }
        }
    }
}

struct W1dgetWidget: Widget {
    static let kind = WidgetKinds.regular

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: Self.kind, intent: SelectWidgetIntent.self, provider: SpecProvider()) { entry in
            SpecWidgetView(entry: entry)
        }
        .configurationDisplayName("W1dget")
        .description("Any widget you made or added in W1dget.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
        // FittedContent keeps the margin, so it is the same here and in the app.
        .contentMarginsDisabled()
    }
}

struct W1dgetLiveWidget: Widget {
    static let kind = WidgetKinds.live

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: Self.kind, intent: SelectLiveWidgetIntent.self, provider: LiveSpecProvider()) { entry in
            SpecWidgetView(entry: entry)
        }
        .configurationDisplayName("W1dget Live")
        .description("For your widgets that update every few seconds.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
        // FittedContent keeps the margin, so it is the same here and in the app.
        .contentMarginsDisabled()
    }
}

@main
struct W1dgetBundle: WidgetBundle {
    init() {
        // Capture this build's identity before a rebuild can replace the binary on disk.
        _ = BuildStamp.launched
    }

    var body: some Widget {
        W1dgetWidget()
        W1dgetLiveWidget()
    }
}
