import SwiftUI
import W1dgetKit

/// Ask for a widget in your own words. The one loud thing in the app.
struct ComposerView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("draft") private var draft = ""
    @FocusState private var focused: Bool

    private static let field = RoundedRectangle(cornerRadius: 11, style: .continuous)
    private static let example = "tomorrow's weather, and if I need an umbrella"

    static let ideas = [
        "The weather in Paris with a chart of the next hours",
        "A countdown to my holiday on 14 February",
        "Sunrise and sunset where I live, with the light left today",
        "The headlines from the BBC, each one clickable",
        "A checklist for my morning routine that resets every day",
        "How the euro did against the dollar this month",
        "A quote from a different philosopher every morning",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("What should your Mac show you?")
                .font(Theme.title)
                .foregroundStyle(Theme.onSpruce)
                .padding(.trailing, 90)
                .accessibilityHidden(true)
            TextField("What should your Mac show you?", text: $draft,
                      prompt: Text("For example: \(Self.example)").foregroundStyle(Theme.onSpruceQuiet), axis: .vertical)
                .textFieldStyle(.plain)
                .font(Theme.composer)
                .foregroundStyle(Theme.onSpruce)
                .tint(Theme.butter)
                .lineLimit(1...5)
                .focused($focused)
                .onSubmit(create)
                .padding(.horizontal, 14).padding(.vertical, 11)
                .background { Self.field.fill(.black.opacity(0.22)).onTapGesture { focused = true } }
                .overlay { Self.field.strokeBorder(focused ? Theme.butter : Theme.onSpruce.opacity(0.45), lineWidth: focused ? 2 : 1).allowsHitTesting(false) }
            HStack(spacing: 14) {
                AgentMenu().foregroundStyle(Theme.onSpruce)
                Menu {
                    ForEach(Self.ideas, id: \.self) { idea in Button(idea) { draft = idea; focused = true } }
                } label: { MenuLabel("Try an idea") }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .foregroundStyle(Theme.onSpruceQuiet)
                .fixedSize()
                Spacer()
                Button(action: create) { Label("Create", systemImage: "arrow.up").labelStyle(TrailingIcon()) }
                    .buttonStyle(.soft(.butter))
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .background { RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.spruce).onTapGesture { focused = true } }
        .environment(\.colorScheme, .dark)
        .overlay(alignment: .topTrailing) {
            Pocket(model.maker.isWorking ? .working : model.maker.jobs.last?.state == .done ? .happy : .calm, width: 66)
                .offset(x: -28, y: -20)
                .allowsHitTesting(false)
        }
        .padding(.top, 20)
        .onChange(of: model.wantsComposer, initial: true) {
            if model.wantsComposer { focused = true; model.wantsComposer = false }
        }
    }

    private func create() {
        // The draft stays until the request is really on its way.
        model.ask(draft) { draft = "" }
    }

    private struct TrailingIcon: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 6) { configuration.title; configuration.icon.imageScale(.small) }
        }
    }
}

/// Which agent does the work, or the way to get one.
struct AgentMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let maker = model.maker
        if let agent = maker.agent {
            Menu {
                ForEach(maker.agents) { choice in
                    Toggle(isOn: Binding(get: { choice == agent }, set: { _ in maker.preferred = choice })) {
                        Label { Text(choice.name) } icon: { choice.app?.menuIcon }
                    }
                }
                Divider()
                Button("Your AI apps…") { model.showsConnect = true }
            } label: { HStack(spacing: 6) { if let app = agent.app { AppIcon(app: app, size: 20) }; MenuLabel(agent.name) } }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .fixedSize()
            .help("The agent that makes the widget. It uses your own account.")
        } else if maker.installed != nil {
            Button("Choose who makes it…") { model.connectReason = .making; model.showsConnect = true }.buttonStyle(.plain)
        }
    }
}

/// A request on its way, or how it ended.
struct JobRow: View {
    @Environment(AppModel.self) private var model
    @DeveloperMode private var developer
    let job: WidgetMaker.Job
    @State private var showsDetails = false

    var body: some View {
        // Side by side where there is room, below each other in the inspector.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) { words.frame(minWidth: 300, maxWidth: .infinity, alignment: .leading); buttons }
            VStack(alignment: .leading, spacing: 12) { words; buttons.frame(maxWidth: .infinity, alignment: .trailing) }
        }
        .padding(16)
        .background(Theme.field, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line) }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(Theme.group).foregroundStyle(Theme.text)
            Text(subtitle).font(Theme.body).foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if job.state == .working { StageBar(reached: job.furthest).padding(.top, 4) }
        }
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            if developer, !job.details.isEmpty {
                Button("Show output") { showsDetails = true }.buttonStyle(.plainLink)
                    .popover(isPresented: $showsDetails) { ScrollView { CodeBlock(text: job.details).padding() }.frame(width: 560, height: 360) }
            }
            switch job.state {
            case .working:
                Button("Stop") { model.maker.stop(job.id) }.buttonStyle(.soft)
            case .stopping:
                ProgressView().controlSize(.small)
            case .done:
                if job.isChange { Button("Undo") { model.undo(job) }.buttonStyle(.soft) }
                Button(job.isChange ? "Keep" : "Dismiss") { model.maker.dismiss(job.id) }
                    .buttonStyle(.plainLink(job.isChange ? Theme.accent : Theme.secondary))
                if !job.isChange, let widget = job.widget {
                    Button("Open widget") { model.selection = widget; model.maker.dismiss(job.id) }.buttonStyle(.soft(.main))
                }
            case .needsAccess:
                Button("Dismiss") { model.maker.dismiss(job.id) }.buttonStyle(.plainLink(Theme.secondary))
                Button("Copy request") { copyToPasteboard(job.handover) }.buttonStyle(.soft)
                    .help("Paste it in any AI app that is connected to W1dget.")
                if model.maker.installed?[job.agent] != nil {
                    Button("Continue in \(job.agent.name)") { model.continueInTerminal(job) }.buttonStyle(.soft(.main))
                }
            case .stopped, .failed:
                Button("Dismiss") { model.maker.dismiss(job.id) }.buttonStyle(.plainLink(Theme.secondary))
                Button("Copy request") { copyToPasteboard(job.request) }.buttonStyle(.soft)
                Button("Try again") { model.retry(job) }.buttonStyle(.soft(.main))
            }
        }
        .fixedSize()
    }

    private var title: String {
        switch job.state {
        case .working: job.stage.title
        case .done:
            job.isChange ? "Changed" : "\(model.documents.first { $0.id == job.widget }?.spec.name ?? "Your widget") is ready"
        case .stopping: "Stopping…"
        case .stopped: "Stopped"
        case .failed: "That didn't work"
        case .needsAccess(let names): "W1dget can't reach \(names.isEmpty ? "that data" : names.formatted(.list(type: .or)))"
        }
    }

    private var subtitle: String {
        switch job.state {
        case .working, .stopping: "“\(job.request)”"
        case .stopped: "“\(job.request)”" + leftBehind
        case .done: job.reply.isEmpty ? "“\(job.request)”" : job.reply
        case .failed(let why): (job.isKept ? "“\(job.request)” " : "") + why + leftBehind
        case .needsAccess:
            "“\(job.request)”\nHere, \(job.agent.name) sees only W1dget, so nothing was \(job.isChange ? "changed" : "made"). In Terminal it can use your own connections and permissions to find the data."
        }
    }

    /// What a run that didn't finish means for the widget.
    private var leftBehind: String {
        switch job.undo {
        case .undone?: job.isChange ? " Your widget is as it was." : " Nothing was added."
        case .changedSince?: " The widget was changed meanwhile, so it was left as it is."
        case .nothingToUndo?: ""
        case nil: job.hasSaved ? " The unfinished widget is below." : ""
        }
    }
}

/// How far along a run is. It never claims a percentage, because nobody knows it.
private struct StageBar: View {
    let reached: Int
    var body: some View {
        HStack(spacing: 4) {
            ForEach(WidgetMaker.Stage.allCases, id: \.rawValue) { step in
                Capsule().fill(step.rawValue <= reached ? Theme.accent : Theme.line).frame(width: 34, height: 4)
            }
        }
        .animation(.easeOut(duration: 0.3), value: reached)
        .accessibilityHidden(true)
    }
}
