import SwiftUI
import W1dgetKit

/// The first minute: get a widget, connect the apps already on this Mac, see how it gets onto the
/// desktop. Each step can be skipped, and Help > Welcome to W1dget brings it back.
struct WelcomeView: View {
    static let key = "welcomed"

    @Environment(AppModel.self) private var model
    let finish: () -> Void
    @State private var step = Step.pick
    @State private var picked: [String] = []
    @State private var added: WidgetDocument?
    @State private var needsPicking = false

    enum Step: Int, CaseIterable { case pick, connect, place }

    private static let choices = ["plant", "rain", "moon", "clocks", "coffee", "dice"]

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                Pocket(step == .place ? .happy : .calm, width: 74).padding(.bottom, 6)
                Text(title).font(.system(size: 28, weight: .bold)).accessibilityAddTraits(.isHeader)
                Text(subtitle).font(.system(size: 15)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: 520).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 34)
            ScrollView {
                Group {
                    switch step {
                    case .pick: pick
                    case .connect: connect
                    case .place:
                        let size = added.map { ShownSize.of($0, families: $0.spec.supportedFamilies) } ?? .medium
                        PlaceSteps(name: needsPicking ? added?.spec.name : nil, kind: added?.spec.effectiveLiveSeconds == nil ? "W1dget" : "W1dget Live", size: size)
                            .frame(maxWidth: 700)
                            .task {
                                guard let added else { return }
                                // Someone back here may have a widget on the desktop already. Leave that one alone.
                                needsPicking = await model.canSwap(size, live: added.spec.effectiveLiveSeconds != nil)
                                if !needsPicking { model.showOnDesktop(WidgetInstance(document: added), family: size) }
                            }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 28)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            Divider()
            HStack(spacing: 14) {
                HStack(spacing: 6) {
                    ForEach(Step.allCases, id: \.rawValue) { one in
                        Capsule().fill(one == step ? Theme.accent : Theme.line).frame(width: one == step ? 22 : 8, height: 8)
                    }
                }
                .accessibilityElement().accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")
                if step != .pick {
                    Button("Back") { step = step == .place ? .connect : .pick }.buttonStyle(.plainLink(Theme.secondary)).disabled(!model.connections.working.isEmpty)
                }
                Spacer()
                if step == .pick { Button("Skip") { go(on: false) }.buttonStyle(.plainLink(Theme.secondary)).disabled(!model.connections.working.isEmpty) }
                Button(next) { go(on: true) }.buttonStyle(.soft(.main)).keyboardShortcut(.defaultAction)
                    .disabled(step == .pick && picked.isEmpty || !model.connections.working.isEmpty)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
        .animation(.easeOut(duration: 0.2), value: step)
    }

    private var title: String {
        switch step {
        case .pick: "Pick your first widgets"
        case .connect: model.connections.found.isEmpty ? "Who should make new ones?" : "Your AI apps can make more"
        case .place: added == nil ? "Put widgets on your desktop" : "Put it on your desktop"
        }
    }

    private var subtitle: String {
        switch step {
        case .pick: "Widgets are small live windows for your desktop. These work right away, and everything can be changed later."
        case .connect:
            model.connections.found.isEmpty
                ? "W1dget works with the AI apps you use, on your own account. The gallery works without one."
                : "W1dget adds itself to the apps on your Mac, so you can ask any of them for a widget. You can disconnect one here."
        case .place: "macOS lets only you do this part. It takes a few seconds."
        }
    }

    private var next: String {
        switch step {
        case .pick: picked.count > 1 ? "Add \(picked.count) widgets" : "Add widget"
        case .connect: model.documents.isEmpty ? "Go to the gallery" : "Continue"
        case .place: "Start using W1dget"
        }
    }

    private func go(on: Bool) {
        switch step {
        case .pick:
            if on {
                for item in GalleryItem.all where picked.contains(item.id) {
                    let doc = model.add(item.spec, note: "Added from the gallery")
                    ShownSize.set(item.size, for: doc.id)
                    added = doc
                }
                // Coming back here is for picking more, not the same ones again.
                picked = []
                model.place = .widgets
            }
            step = .connect
        case .connect:
            // Without a widget there is nothing to put on the desktop yet.
            if model.documents.isEmpty { finish(); model.place = .gallery } else { step = .place }
        case .place: finish()
        }
    }

    private var pick: some View {
        WidgetGrid {
            ForEach(GalleryItem.all.filter { Self.choices.contains($0.id) }) { item in
                PickTile(item: item, isPicked: picked.contains(item.id)) {
                    if let index = picked.firstIndex(of: item.id) { picked.remove(at: index) } else { picked.append(item.id) }
                }
            }
        }
        .environment(\.gridColumns, 4)
        .frame(width: 4 * (WidgetGrid.track + WidgetGrid.gap) - WidgetGrid.gap)
    }

    private var connect: some View {
        VStack(alignment: .leading, spacing: 16) {
            AppsList(allowsDisconnecting: true)
            MoreApps()
        }
        .frame(maxWidth: 560)
        .task {
            await model.connections.look()
            if model.settings.mcpEnabled { await model.connections.connectFound() }
            await model.maker.locateAgents()
        }
    }
}

private struct PickTile: View {
    @Environment(AppModel.self) private var model
    let item: GalleryItem
    let isPicked: Bool
    let toggle: () -> Void
    @State private var shown: Pictures.Shown?

    var body: some View {
        WidgetTile(shown: shown, spec: item.spec, family: item.size, status: isPicked ? "Picked" : "", action: toggle) { Text(item.spec.name) }
            .overlay(alignment: .top) {
                RoundedRectangle(cornerRadius: WidgetFamilyKind.cornerRadius + 4, style: .continuous).strokeBorder(Theme.accent, lineWidth: 3)
                    .frame(width: item.size.previewSize.width + 8, height: item.size.previewSize.height + 8).offset(y: -4)
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 24)).symbolRenderingMode(.palette)
                            .foregroundStyle(Theme.onAccent, Theme.accent).offset(x: 6, y: -10)
                    }
                    .opacity(isPicked ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .accessibilityAddTraits(isPicked ? .isSelected : [])
            .task(id: SystemLook.shared.isDark) { await model.picture(of: item) { shown = $0 } }
            .layoutValue(key: WidgetGrid.Family.self, value: item.size)
    }
}

/// Said once on the home page: which apps W1dget connected by itself, or one it couldn't.
struct AppNews: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let connections = model.connections
        let news = AgentApp.all.filter { connections.news.contains($0.id) }
        if !news.isEmpty {
            line(news, "\(news.count > 3 ? "\(news.count) of your AI apps" : news.map(\.name).formatted(.list(type: .and))) can now make widgets for you.", "See how") { model.showsConnect = true } close: { connections.seen() }
        } else if let app = connections.suggestion {
            line([app], "\(app.name) can make widgets for you too.", "Connect it") {
                Task { await connections.connect(app); await model.maker.locateAgents(); model.showsConnect = true }
            } close: { connections.decline(app) }
        }
    }

    /// Optional, so it stays a quiet line: it must not look like a step you have to take.
    private func line(_ apps: [AgentApp], _ text: String, _ button: String, action: @escaping () -> Void, close: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) { ForEach(apps.prefix(4)) { AppIcon(app: $0, size: 22) } }
            Text(text).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            if apps.contains(where: { model.connections.working.contains($0.id) }) { ProgressView().controlSize(.small) } else {
                Button(button, action: action).buttonStyle(.plainLink)
            }
            Spacer(minLength: 8)
            Button(action: close) { Image(systemName: "xmark").imageScale(.small).frame(width: 24, height: 24).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(Theme.secondary).help("Dismiss").accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 4)
    }
}
