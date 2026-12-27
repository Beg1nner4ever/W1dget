import SwiftUI
import W1dgetKit

/// Where the widget's data comes from, and whether it arrived.
struct DataPane: View {
    @Environment(AppModel.self) private var model
    let document: WidgetDocument
    let context: DataContext?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if document.spec.dataSources.isEmpty {
                    Text("This widget shows no live data.").foregroundStyle(Theme.muted)
                }
                if let error = context?.errors[ScriptEngine.errorKey] {
                    Panel {
                        Text("The widget's script failed").font(Theme.font(12, .semibold)).foregroundStyle(Theme.danger)
                        Text(error).foregroundStyle(Theme.muted).textSelection(.enabled)
                    }
                }
                ForEach(document.spec.dataSources) { SourcePanel(document: document, source: $0, context: context) }
            }
            .padding([.horizontal, .bottom], 14)
        }
    }
}

private struct SourcePanel: View {
    @Environment(AppModel.self) private var model
    let document: WidgetDocument
    let source: DataSource
    let context: DataContext?
    @State private var showsText = false

    private var health: DataSourceHealth? { context?.sourceHealth[source.id] }
    private var waiting: Bool { source.isCommand && !model.isApproved(source.command) }
    private var failed: Bool {
        guard let errorAt = health?.lastErrorAt else { return false }
        return health?.lastSuccessAt.map { errorAt > $0 } ?? true
    }

    var body: some View {
        Panel {
            HStack {
                Text(source.id).font(Theme.font(12, .semibold)).lineLimit(1)
                Spacer()
                Tag(text: state.text, color: state.color)
            }
            if let at = health?.lastSuccessAt {
                Text("last updated \(at.formatted(.relative(presentation: .named)))").foregroundStyle(Theme.muted)
            }
            if failed, !waiting, let error = health?.lastError {
                Text(error).foregroundStyle(Theme.danger).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if !source.secretNames.isEmpty {
                HStack {
                    Text("uses \(source.secretNames.joined(separator: ", "))").foregroundStyle(Theme.muted)
                    Spacer()
                    SettingsLink { Text("keys") }.buttonStyle(.bracket(.bare))
                }
            }
            DisclosureGroup(isExpanded: $showsText) {
                CodeBlock(text: source.isCommand ? source.command : source.isScript ? source.script : source.url).padding(.top, 6)
                if source.isCommand, !waiting {
                    Button("stop allowing it") { model.revoke(source.command) }.buttonStyle(.bracket(.danger)).padding(.top, 4)
                }
            } label: {
                Text(source.isCommand ? "command" : source.isScript ? "script" : "web address").foregroundStyle(Theme.muted)
            }
        }
    }

    private var state: (text: String, color: Color) {
        if waiting { return ("needs your ok", Theme.warning) }
        if failed { return (context?.values[source.id] == nil ? "failed" : "failed, showing old data", Theme.danger) }
        return health?.lastSuccessAt == nil ? ("no data yet", Theme.muted) : ("ok", Theme.accentText)
    }
}

/// How the widget behaves and where to find it.
struct SetupPane: View {
    @Environment(AppModel.self) private var model
    let document: WidgetDocument

    private static let live = [0, 1, 2, 5, 10, 30, 60]
    private static let minutes = [15, 30, 60, 180, 360, 720, 1440]

    var body: some View {
        let spec = document.spec
        let kind = spec.effectiveLiveSeconds == nil ? "W1dget" : "W1dget Live"
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Panel {
                    Kicker("put it on your desktop")
                    VStack(alignment: .leading, spacing: 6) {
                        Text("1. Right-click the desktop, then Edit Widgets.")
                        Text("2. Find \(kind) and drag in a size.")
                        Text("3. Right-click it, Edit “\(kind)”, and pick \(spec.name).")
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                Panel {
                    Kicker("look")
                    Segments(label: "Appearance", options: [(.auto, "auto"), (.light, "light"), (.dark, "dark")],
                             selection: Binding(get: { spec.appearance }, set: { model.setAppearance($0, of: document) }))
                    Text("Auto follows your Mac. While other windows are in front, macOS may tint widgets unless you choose full color in System Settings > Desktop & Dock.")
                        .font(Theme.font(11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                if !spec.dataSources.isEmpty {
                    Panel {
                        Kicker("updates")
                        choice("Every", Self.minutes, current: spec.effectiveRefreshMinutes, title: Self.name(minutes:)) { value in
                            change("Refreshes every \(Self.name(minutes: value))") { $0.refreshMinutes = value }
                        }
                        if spec.dataSources.contains(where: \.isCommand) {
                            choice("Live", Self.live, current: spec.liveSeconds, title: { $0 == 0 ? "off" : "every \($0) s" }) { value in
                                change(value == 0 ? "Live updates off" : "Live updates every \(value) s") { $0.liveSeconds = value }
                            }
                            Text("Live reruns the command that often while your display is on. The widget then belongs in “W1dget Live”.")
                                .font(Theme.font(11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if !spec.parameters.isEmpty { VariantsPanel(document: document) }
                Button("delete widget") { model.pendingDeletion = document }.buttonStyle(.bracket(.danger))
            }
            .padding([.horizontal, .bottom], 14)
        }
    }

    private func change(_ note: String, _ edit: (inout WidgetSpec) -> Void) {
        var doc = document
        edit(&doc.spec)
        if doc.spec != document.spec { model.save(doc, note: note) }
    }

    private func choice(_ label: String, _ values: [Int], current: Int, title: @escaping (Int) -> String, set: @escaping (Int) -> Void) -> some View {
        Picker(label, selection: Binding(get: { current }, set: set)) {
            ForEach(values.contains(current) ? values : (values + [current]).sorted(), id: \.self) { Text(title($0)).tag($0) }
        }
    }

    private static func name(minutes: Int) -> String {
        minutes % 1440 == 0 ? (minutes == 1440 ? "day" : "\(minutes / 1440) days")
            : minutes % 60 == 0 ? (minutes == 60 ? "hour" : "\(minutes / 60) hours") : "\(minutes) minutes"
    }
}

/// Every saved design, newest first.
struct HistoryPane: View {
    @Environment(AppModel.self) private var model
    let document: WidgetDocument
    @State private var versions: [WidgetVersion] = []

    var body: some View {
        let current = versions.first { $0.spec == document.spec }?.id
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(versions) { version in
                    let isCurrent = version.id == current
                    let shown = model.previewVersion.map { $0.id == version.id } ?? isCurrent
                    Button { model.previewVersion = isCurrent ? nil : version } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(version.createdAt.formatted(.relative(presentation: .named))).font(Theme.font(12, .medium))
                                Spacer()
                                if isCurrent { Tag(text: "current", color: Theme.accentText) }
                            }
                            Text(version.note ?? "Design update").foregroundStyle(Theme.muted).lineLimit(3)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(shown ? Theme.raised : .clear, in: RoundedRectangle(cornerRadius: Theme.small))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(version.createdAt.formatted(date: .complete, time: .shortened))
                    .accessibilityAddTraits(shown ? .isSelected : [])
                }
            }
            .padding([.horizontal, .bottom], 14)
        }
        .task(id: document.updatedAt) { versions = model.store.versions(of: document.id) }
    }
}

/// The spec itself, editable.
struct CodePane: View {
    @Environment(AppModel.self) private var model
    let document: WidgetDocument
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        let dirty = text != document.spec.prettyJSON
        VStack(alignment: .leading, spacing: 10) {
            TextEditor(text: $text)
                .font(Theme.font(11))
                .scrollContentBackground(.hidden)
                .autocorrectionDisabled()
                .padding(6)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.small))
                .overlay(RoundedRectangle(cornerRadius: Theme.small).strokeBorder(Theme.border))
                .accessibilityLabel("Widget JSON")
            if let error { Text(error).foregroundStyle(Theme.danger).lineLimit(4).textSelection(.enabled) }
            HStack {
                Button("copy") { copyToPasteboard(text) }.buttonStyle(.bracket)
                Spacer()
                Button("undo edits") { text = document.spec.prettyJSON; error = nil }.buttonStyle(.bracket).disabled(!dirty)
                Button("save") { save() }.buttonStyle(.bracket(.primary)).disabled(!dirty)
            }
        }
        .padding([.horizontal, .bottom], 14)
        .onAppear { text = document.spec.prettyJSON }
        .onChange(of: document.spec) { old, new in
            // Follow an agent's change, unless the user is in the middle of their own.
            if text == old.prettyJSON { text = new.prettyJSON }
        }
    }

    private func save() {
        do {
            let spec = try WidgetMCPServer.validatedSpec(json: text)
            var doc = document
            doc.spec = spec
            error = nil
            model.save(doc, note: "Edited by hand")
            text = spec.prettyJSON
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Variants

struct VariantsPanel: View {
    @Environment(AppModel.self) private var model
    let document: WidgetDocument
    @State private var open: UUID?

    var body: some View {
        Panel {
            Kicker("variants")
            Text("The same widget with other settings. Each one appears in the desktop picker.")
                .font(Theme.font(11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            ForEach(document.variants) { variant in
                VariantEditor(document: document, variant: variant, isOpen: Binding(
                    get: { open == variant.id },
                    set: { open = $0 ? variant.id : nil; if $0 { model.variantID = variant.id } }
                ))
            }
            Button("add variant") {
                let variant = WidgetVariant(name: model.newVariantName(for: document))
                model.saveVariant(variant, in: document)
                model.variantID = variant.id
                open = variant.id
            }
            .buttonStyle(.bracket)
        }
    }
}

struct VariantEditor: View {
    @Environment(AppModel.self) private var model
    let document: WidgetDocument
    let variant: WidgetVariant
    @Binding var isOpen: Bool
    @State private var name = ""
    @State private var values: [String: JSONValue] = [:]
    @State private var confirmsDelete = false

    /// Only values that differ from the defaults, so the variant follows the rest.
    private func overrides(_ values: [String: JSONValue]) -> [String: JSONValue] {
        let defaults = document.spec.parameterValues()
        return document.spec.parameterValues(values).filter { defaults[$0.key] != $0.value }
    }

    private var draft: WidgetVariant {
        var out = variant
        out.name = name.trimmingCharacters(in: .whitespaces)
        out.values = overrides(values)
        return out
    }

    private var problem: String? {
        if draft.name.isEmpty { return "Give it a name." }
        let taken = document.variants.contains { $0.id != variant.id && $0.name.caseInsensitiveCompare(draft.name) == .orderedSame }
        return taken ? "Another variant has this name." : nil
    }

    var body: some View {
        let dirty = draft.name != variant.name || draft.values != overrides(variant.values)
        DisclosureGroup(variant.name, isExpanded: $isOpen) {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Name", text: $name)
                ForEach(document.spec.parameters) { field($0) }
                if dirty, let problem { Text(problem).foregroundStyle(Theme.danger) }
                HStack {
                    Button("delete") { confirmsDelete = true }.buttonStyle(.bracket(.danger))
                    Spacer()
                    Button("save") { model.saveVariant(draft, in: document) }.buttonStyle(.bracket(.primary)).disabled(!dirty || problem != nil)
                }
            }
            .textFieldStyle(.roundedBorder)
            .padding(.top, 8)
        }
        .onAppear(perform: load)
        .onChange(of: variant) { load() }
        .confirmationDialog("Delete the variant “\(variant.name)”?", isPresented: $confirmsDelete) {
            Button("Delete", role: .destructive) { model.deleteVariant(variant.id, in: document) }
        } message: { Text("Copies of it on your desktop go blank.") }
    }

    private func load() {
        name = variant.name
        values = document.spec.parameterValues(variant.values)
    }

    @ViewBuilder
    private func field(_ p: WidgetParameter) -> some View {
        switch p.type {
        case .text:
            LabeledContent(p.label) { TextField(p.label, text: Binding(get: { values[p.id]?.plainText ?? "" }, set: { values[p.id] = .string($0) })).labelsHidden() }
        case .number:
            LabeledContent(p.label) { TextField(p.label, value: Binding(get: { values[p.id]?.doubleValue ?? 0 }, set: { values[p.id] = .number($0) }), format: .number).labelsHidden() }
        case .choice:
            Picker(p.label, selection: Binding(get: { values[p.id]?.plainText ?? "" }, set: { values[p.id] = .string($0) })) {
                ForEach(p.options, id: \.self) { Text($0).tag($0) }
            }
        case .toggle:
            Toggle(p.label, isOn: Binding(get: { values[p.id] == .bool(true) }, set: { values[p.id] = .bool($0) }))
        }
    }
}
