import SwiftUI
import W1dgetKit

/// Everything about a widget that can be changed, most useful first.
struct Inspector: View {
    @Environment(AppModel.self) private var model
    @DeveloperMode private var developer
    let document: WidgetDocument
    let context: DataContext?
    @State private var showsCode = false

    private static let minutes = [15, 30, 60, 180, 360, 720, 1440]
    private static let live = [0, 1, 2, 5, 10, 30, 60]

    var body: some View {
        let spec = document.spec
        ScrollView {
            if model.previewVersion != nil {
                VStack(alignment: .leading, spacing: 8) {
                    Text("An earlier version").font(Theme.section)
                    Text("Restore it, or go back to the current one to make changes.").foregroundStyle(Theme.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(22)
            } else {
            VStack(alignment: .leading, spacing: 18) {
                ChangeBox(document: document)
                if !spec.parameters.isEmpty {
                    Divider()
                    OptionsSection(document: document)
                }
                Divider()
                section("Look") {
                    Picker("Look", selection: Binding(get: { spec.appearance }, set: { model.setAppearance($0, of: document) })) {
                        Text("Like my Mac").tag(WidgetAppearance.auto)
                        Text("Light").tag(WidgetAppearance.light)
                        Text("Dark").tag(WidgetAppearance.dark)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                }
                if !spec.dataSources.isEmpty {
                    Divider()
                    updates
                }
                if developer {
                    Divider()
                    section("Developer") {
                        ForEach(spec.dataSources) { SourceDetails(document: document, source: $0, context: context) }
                        Button("Edit code…") { showsCode = true }.buttonStyle(.soft)
                    }
                }
            }
            .padding(22)
            }
        }
        .background(Theme.sidebar.opacity(0.5))
        .sheet(isPresented: $showsCode) { CodeSheet(document: document).environment(model) }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(Theme.section).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private var updates: some View {
        let spec = document.spec
        let id = model.selectedInstance?.id ?? document.id
        let busy = model.fetching[id] != nil
        return section("Updates") {
            choice("Every", Self.minutes, current: spec.effectiveRefreshMinutes, title: Interval.name(minutes:)) { value in
                change("Updates every \(Interval.name(minutes: value))") { $0.refreshMinutes = value }
            }
            if spec.dataSources.contains(where: \.isCommand) {
                choice("Live", Self.live, current: spec.liveSeconds, title: { $0 == 0 ? "Off" : $0 == 1 ? "Every second" : "Every \($0) seconds" }) { value in
                    change(value == 0 ? "Live updates off" : "Live updates every \(value) s") { $0.liveSeconds = value }
                }
            }
            ForEach(problems, id: \.self) { problem in
                Label(problem, systemImage: "exclamationmark.circle.fill").foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text(freshness).foregroundStyle(Theme.secondary)
                Spacer()
                Button(busy ? "Refreshing…" : "Refresh") { model.fetch(id) }.buttonStyle(.plainLink).disabled(busy)
            }
            let allowed = spec.dataSources.filter { $0.isCommand && model.isApproved($0.command) }
            if !allowed.isEmpty {
                HStack {
                    Text("May run a command on your Mac").foregroundStyle(Theme.secondary)
                    Spacer()
                    Button("Stop allowing") { allowed.forEach { model.revoke($0.command) } }.buttonStyle(.plainLink(Theme.danger))
                }
            }
            if spec.dataSources.contains(where: { !$0.secretNames.isEmpty }) {
                HStack {
                    Text("Uses one of your keys").foregroundStyle(Theme.secondary)
                    Spacer()
                    SettingsLink { Text("Keys…") }.buttonStyle(.plainLink)
                }
            }
        }
    }

    private var freshness: String {
        guard let at = context?.sourceHealth.values.compactMap(\.lastSuccessAt).min() else { return "Nothing yet" }
        return "Updated \(at.formatted(.relative(presentation: .named)))"
    }

    /// What stops the widget from showing the latest, in words anyone can use.
    private var problems: [String] {
        guard let context else { return [] }
        var out: [String] = []
        if let error = context.errors[ScriptEngine.errorKey] {
            out.append(developer ? error : "This widget has a mistake in its design. Ask for a change, such as “fix it”.")
        }
        for source in document.spec.dataSources where !(source.isCommand && !model.isApproved(source.command)) {
            guard let health = context.sourceHealth[source.id], let failedAt = health.lastErrorAt, failedAt > health.lastSuccessAt ?? .distantPast else { continue }
            let what = source.purpose.isEmpty ? "Some information" : source.purpose
            let since = health.lastSuccessAt.map { "hasn't updated since \($0.formatted(date: .omitted, time: .shortened)). Showing the last reading." } ?? "couldn't be loaded. Check your internet connection."
            out.append(developer ? "\(source.id): \(health.lastError ?? "failed")" : "\(what) \(since)")
        }
        return Array(Set(out)).sorted()
    }

    private func change(_ note: String, _ edit: (inout WidgetSpec) -> Void) {
        var doc = document
        edit(&doc.spec)
        if doc.spec != document.spec { model.save(doc, note: note) }
    }

    private func choice(_ label: String, _ values: [Int], current: Int, title: @escaping (Int) -> String, set: @escaping (Int) -> Void) -> some View {
        Row(label: label) {
            Picker(label, selection: Binding(get: { current }, set: set)) {
                ForEach(values.contains(current) ? values : (values + [current]).sorted(), id: \.self) { Text(title($0)).tag($0) }
            }
            .labelsHidden().fixedSize()
        }
    }
}

/// "Make it blue": the same agent, for the widget on screen.
struct ChangeBox: View {
    @Environment(AppModel.self) private var model
    let document: WidgetDocument
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ask for a change").font(Theme.section).accessibilityAddTraits(.isHeader)
            if let job = model.maker.job(for: document.id) {
                JobRow(job: job)
            }
            if ![.working, .stopping].contains(model.maker.job(for: document.id)?.state) {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("Ask for a change", text: $text, prompt: Text("Bigger numbers, and a blue background").foregroundStyle(.secondary), axis: .vertical)
                        .textFieldStyle(.plain).font(.system(size: 14)).lineLimit(2...6)
                        .focused($focused)
                        .onSubmit(send)
                    HStack {
                        AgentMenu().foregroundStyle(Theme.secondary)
                        Spacer()
                        Button(action: send) {
                            Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.onAccent)
                                .frame(width: 28, height: 28).background(Theme.accent, in: Circle()).contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .opacity(isEmpty ? 0.4 : 1)
                        .disabled(isEmpty)
                        .accessibilityLabel("Send")
                    }
                }
                .padding(12)
                .background(Theme.field, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(focused ? Theme.accent : Theme.fieldLine, lineWidth: focused ? 2 : 1) }
            }
        }
    }

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private func send() { model.ask(text, changing: document.id) { text = "" } }
}

// MARK: - Options

/// The widget's own settings as a form, and named sets of them, such as one per city.
struct OptionsSection: View {
    @Environment(AppModel.self) private var model
    let document: WidgetDocument
    @State private var naming = false
    @State private var newName = ""
    @State private var deleting: WidgetVariant?

    var body: some View {
        let variant = model.selectedInstance?.variant
        let values = document.spec.parameterValues(variant?.values)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Options").font(Theme.section).accessibilityAddTraits(.isHeader)
                Spacer()
                if !document.variants.isEmpty {
                    @Bindable var model = model
                    Picker("Version", selection: $model.variantID) {
                        Text(document.spec.name).tag(UUID?.none)
                        ForEach(document.variants) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .labelsHidden().frame(maxWidth: 180, alignment: .trailing)
                    .help(variant?.name ?? document.spec.name)
                }
            }
            ForEach(document.spec.parameters) { parameter in
                OptionField(parameter: parameter, value: values[parameter.id] ?? parameter.coerce(nil)) { set(parameter.id, $0, variant) }
                    // A field keeps its own draft, so each set of options needs its own.
                    .id("\(variant?.id.uuidString ?? "") \(parameter.id)")
            }
            HStack {
                Button("Make a second one…") { newName = ""; naming = true }.buttonStyle(.plainLink)
                    .help("The same widget with other options, to have both on your desktop")
                Spacer()
                if let variant { Button("Remove") { deleting = variant }.buttonStyle(.plainLink(Theme.danger)) }
            }
        }
        .alert("Add another \(document.spec.name)", isPresented: $naming) {
            TextField("Name", text: $newName, prompt: Text("Tokyo"))
            Button("Add") { add() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Give it a name, then set its options. You can put both on your desktop.") }
        .confirmationDialog("Remove “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { variant in
            Button("Remove", role: .destructive) { model.deleteVariant(variant.id, in: document) }
        } message: { _ in Text("Copies of it on your desktop go blank.") }
    }

    private func set(_ id: String, _ value: JSONValue, _ variant: WidgetVariant?) {
        guard var variant else { return model.setOption(id, value, of: document) }
        // Only what differs from the widget itself, so the rest follows it.
        let defaults = document.spec.parameterValues()
        variant.values[id] = value
        variant.values = document.spec.parameterValues(variant.values).filter { defaults[$0.key] != $0.value }
        model.saveVariant(variant, in: document)
    }

    private func add() {
        let wanted = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let taken = document.variants.contains { $0.name.caseInsensitiveCompare(wanted) == .orderedSame }
        let variant = WidgetVariant(name: wanted.isEmpty || taken ? model.newVariantName(for: document) : wanted)
        model.saveVariant(variant, in: document)
        model.variantID = variant.id
    }
}

struct OptionField: View {
    let parameter: WidgetParameter
    let value: JSONValue
    let set: (JSONValue) -> Void
    @State private var draft = ""
    @State private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            control
            if let problem { Text(problem).font(Theme.small).foregroundStyle(Theme.danger) }
        }
    }

    private var control: some View {
        Row(label: parameter.label) {
            switch parameter.type {
            case .text, .number:
                TextField(parameter.label, text: $draft, prompt: Text(parameter.placeholder))
                    .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
                    .frame(maxWidth: parameter.type == .number ? 80 : 170)
                    .focused($focused)
                    .onSubmit(save)
                    .onChange(of: focused) { if !focused { save() } }
                    .onChange(of: draft) { problem = nil }
                    .onChange(of: value, initial: true) { if !focused { draft = value.plainText } }
            case .choice:
                let picker = Picker(parameter.label, selection: Binding(get: { value.plainText }, set: { set(.string($0)) })) {
                    ForEach(parameter.options, id: \.self) { Text($0).tag($0) }
                }.labelsHidden()
                // As wide as its longest choice, but never wider than the sidebar.
                ViewThatFits(in: .horizontal) { picker.fixedSize(); picker }
            case .toggle:
                Toggle(parameter.label, isOn: Binding(get: { value == .bool(true) }, set: { set(.bool($0)) })).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
        }
    }

    private func save() {
        let new: JSONValue
        if parameter.type == .number {
            // Numbers as people write them here, such as 1,5.
            guard let number = try? Double(draft, format: .number) else { problem = "Enter a number"; return }
            guard parameter.allows(number) else { problem = bounds; return }
            new = .number(number)
        } else {
            new = .string(draft.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if new != value { set(new) }
    }

    private var bounds: String {
        switch (parameter.min, parameter.max) {
        case let (min?, max?): "Between \(min.formatted()) and \(max.formatted())"
        case let (min?, nil): "At least \(min.formatted())"
        case let (nil, max?): "At most \(max.formatted())"
        case (nil, nil): ""
        }
    }
}

// MARK: - Developer mode

struct SourceDetails: View {
    @Environment(AppModel.self) private var model
    let document: WidgetDocument
    let source: DataSource
    let context: DataContext?

    var body: some View {
        let health = context?.sourceHealth[source.id]
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                Text(source.isCommand ? "Command" : source.isScript ? "Script" : "Address").font(Theme.small).foregroundStyle(Theme.secondary)
                CodeBlock(text: source.isCommand ? source.command : source.isScript ? source.script : source.url)
                if let error = health?.lastError { Text(error).foregroundStyle(Theme.danger).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                if let value = context?.values[source.id] {
                    Text("Latest result, long lists and texts shortened").font(Theme.small).foregroundStyle(Theme.secondary)
                    CodeBlock(text: value.sample(limit: 1500))
                }
            }
            .padding(.top, 6)
        } label: {
            HStack {
                Text(source.id).font(.system(size: 12, weight: .medium, design: .monospaced))
                Text(source.isCommand ? "command" : source.isScript ? "script" : "web").foregroundStyle(Theme.secondary)
            }
        }
    }
}

/// The spec itself, editable.
struct CodeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let document: WidgetDocument
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        let dirty = text != document.spec.prettyJSON
        VStack(alignment: .leading, spacing: 12) {
            Text("\(document.spec.name) code").font(Theme.title)
            TextEditor(text: $text)
                .font(.system(size: 12, design: .monospaced))
                .scrollContentBackground(.hidden)
                .autocorrectionDisabled()
                .padding(6)
                .background(Theme.field, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line))
                .accessibilityLabel("Widget JSON")
            if let error { Text(error).foregroundStyle(Theme.danger).lineLimit(4).textSelection(.enabled) }
            HStack {
                Button("Copy") { copyToPasteboard(text) }.buttonStyle(.soft)
                Spacer()
                Button("Close") { dismiss() }.buttonStyle(.soft).keyboardShortcut(.cancelAction)
                Button("Undo edits") { text = document.spec.prettyJSON; error = nil }.buttonStyle(.soft).disabled(!dirty)
                Button("Save") { save() }.buttonStyle(.soft(.main)).disabled(!dirty)
            }
        }
        .padding(24)
        .frame(width: 720, height: 560)
        .background(Theme.canvas)
        .foregroundStyle(Theme.text)
        .font(Theme.body)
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
