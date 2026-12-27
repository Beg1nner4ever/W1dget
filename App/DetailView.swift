import AppKit
import ImageIO
import SwiftUI
import W1dgetKit

/// One widget on your wallpaper, its earlier versions below, and what you can change beside it.
struct DetailView: View {
    @Environment(AppModel.self) private var model
    let document: WidgetDocument
    @State private var output: ScriptEngine.Output?
    @State private var family: WidgetFamilyKind?

    private var instance: WidgetInstance { model.selectedInstance ?? WidgetInstance(document: document) }
    private var spec: WidgetSpec { model.previewVersion?.spec ?? document.spec }
    private var families: [WidgetFamilyKind] {
        let supported = spec.supportedFamilies
        return supported.isEmpty ? WidgetFamilyKind.allCases : supported
    }
    private var shown: WidgetFamilyKind {
        family.flatMap { families.contains($0) ? $0 : nil } ?? ShownSize.of(document, families: families)
    }

    var body: some View {
        // Measured here, so that no text on it can push the page past the window.
        GeometryReader { geo in
        HStack(spacing: 0) {
            VStack(spacing: 16) {
                PermissionCard(document: document)
                WidgetCanvas(output: output, family: shown, isOldVersion: model.previewVersion != nil, instance: instance)
                    .overlay(alignment: .bottom) { controls.padding(.bottom, 16) }
                if model.pendingCommands(document).isEmpty, geo.size.height > 480 { VersionStrip(document: document) }
            }
            .padding(24)
            .frame(width: max(0, geo.size.width - 337), height: geo.size.height)
            Divider()
            Inspector(document: document, context: output?.context).frame(width: 336)
        }
        }
        .task(id: RenderKey(spec: spec, revision: model.revision, variant: instance.variant)) {
            output = await model.render(instance, spec: spec)
        }
        .onExitCommand { if model.previewVersion != nil { model.previewVersion = nil } else { model.selection = nil } }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { model.selection = nil } label: { Label("My widgets", systemImage: "chevron.left") }.help("My widgets (⌘[)")
            }
            ToolbarItem(placement: .primaryAction) {
                Menu { WidgetMenu(document: document) } label: { Label("More", systemImage: "ellipsis") }.menuIndicator(.hidden)
            }
            if #available(macOS 26.0, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
            ToolbarItem(placement: .primaryAction) {
                Button { model.placing = document } label: {
                    Label("Put on desktop", systemImage: "macwindow.badge.plus").labelStyle(.titleAndIcon)
                }
                .help("How to put it on your desktop (⌘D)")
            }
        }
    }

    /// Floats on the canvas: which size, or what to do with an earlier version.
    @ViewBuilder
    private var controls: some View {
        Group {
            if let version = model.previewVersion {
                HStack(spacing: 10) {
                    Text(version.createdAt.formatted(date: .abbreviated, time: .shortened)).padding(.leading, 8)
                    Button("Back to current") { model.previewVersion = nil }.buttonStyle(.soft)
                    Button("Restore this design") { model.restore(version, in: document) }.buttonStyle(.soft(.main))
                }
            } else if families.count > 1 {
                Picker("Size", selection: Binding(get: { shown }, set: { family = $0; ShownSize.set($0, for: document.id) })) {
                    ForEach(families) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
        }
        .padding(6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct WidgetCanvas: View {
    @Environment(AppModel.self) private var model
    let output: ScriptEngine.Output?
    let family: WidgetFamilyKind
    let isOldVersion: Bool
    let instance: WidgetInstance
    @AppStorage("onWallpaper") private var onWallpaper = true
    @State private var wallpaper: NSImage?

    var body: some View {
        let outline = RoundedRectangle(cornerRadius: 18, style: .continuous)
        GeometryReader { geo in
            let size = family.previewSize
            let scale = max(0.3, min(1, (geo.size.width - 48) / size.width, (geo.size.height - 110) / size.height))
            ZStack {
                if onWallpaper, let wallpaper {
                    // Clipping hides the overflow but still lets it take clicks from what's around it.
                    Color.clear.overlay { Image(nsImage: wallpaper).resizable().scaledToFill() }.clipped().allowsHitTesting(false)
                } else {
                    Theme.sidebar
                }
                if let output {
                    WidgetPicture(spec: output.spec, family: family, context: output.context)
                        // Buttons work here as on the desktop, but not on an old version.
                        .environment(\.specActionButton, isOldVersion ? nil : buttons)
                        .shadow(color: .black.opacity(0.25), radius: 16, y: 7)
                        .scaleEffect(scale)
                        .frame(width: size.width * scale, height: size.height * scale)
                        .offset(y: -16)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(minHeight: 120)
        .clipShape(outline)
        .contentShape(outline)
        .overlay(alignment: .topTrailing) {
            if wallpaper != nil {
                Button { onWallpaper.toggle() } label: {
                    Image(systemName: onWallpaper ? "photo.fill" : "photo").frame(width: 32, height: 28)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(onWallpaper ? "Show on a plain background" : "Show on your wallpaper")
                .accessibilityLabel("Show on your wallpaper")
                .accessibilityAddTraits(onWallpaper ? .isSelected : [])
                .padding(12)
            }
        }
        .task { wallpaper = await Wallpaper.load() }
    }

    private var buttons: SpecActionButtonMaker {
        let model = model, instance = instance
        return SpecActionButtonMaker { action, label in
            AnyView(Button { model.perform(action, for: instance) } label: { label }.buttonStyle(.plain))
        }
    }
}

enum Wallpaper {
    /// The desktop picture, scaled down. Skips folders macOS would ask permission for.
    @MainActor static func load() async -> NSImage? {
        guard let screen = NSScreen.main, let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return nil }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if ["Desktop", "Documents", "Downloads", "Library/Mobile Documents"].contains(where: { url.path.hasPrefix("\(home)/\($0)/") }) { return nil }
        let image = await Task.detached(priority: .utility) { () -> CGImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 2000,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ] as CFDictionary)
        }.value
        return image.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
    }
}

/// All kept versions, also when the window has no room for the strip below the widget.
struct HistorySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let document: WidgetDocument
    @State private var versions: [WidgetVersion] = []

    var body: some View {
        let current = versions.first { $0.spec == document.spec }?.id
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Earlier versions of “\(document.spec.name)”").font(Theme.title).lineLimit(2)
                Text(versions.count > 1 ? "Pick one to look at it. Nothing changes until you restore it." : "There are none yet. Every change you make is kept here.")
                    .foregroundStyle(Theme.secondary)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 172), alignment: .leading)], alignment: .leading, spacing: 18) {
                    ForEach(versions) { version in
                        VersionThumb(document: document, version: version, isCurrent: version.id == current, isShown: model.previewVersion?.id == version.id) {
                            model.selection = document.id
                            model.previewVersion = version.id == current ? nil : version
                            dismiss()
                        }
                    }
                }
                .padding(4)
            }
            HStack {
                Text("W1dget keeps the latest \(SpecStore.maxVersions).").foregroundStyle(Theme.secondary)
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.soft(.main)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 620, height: 460)
        .background(Theme.canvas)
        .foregroundStyle(Theme.text)
        .font(Theme.body)
        .task { versions = model.store.versions(of: document.id) }
    }
}

/// Every design this widget has had, as pictures. Hidden until there is something to go back to.
struct VersionStrip: View {
    @Environment(AppModel.self) private var model
    let document: WidgetDocument
    @State private var versions: [WidgetVersion] = []

    var body: some View {
        let current = versions.first { $0.spec == document.spec }?.id
        VStack(alignment: .leading, spacing: 10) {
            if versions.count > 1 {
                HStack(alignment: .firstTextBaseline) {
                    Text("Earlier versions").font(Theme.section)
                    Spacer()
                    if model.previewVersion != nil {
                        Text("Shown with today's data").font(Theme.small).foregroundStyle(Theme.secondary)
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(versions) { version in
                            VersionThumb(document: document, version: version, isCurrent: version.id == current,
                                         isShown: model.previewVersion.map { $0.id == version.id } ?? (version.id == current)) {
                                model.previewVersion = version.id == current ? nil : version
                            }
                        }
                    }
                    .padding(3)
                }
                .frame(height: 108)
            }
        }
        .task(id: document.updatedAt) { versions = model.store.versions(of: document.id) }
    }
}

struct VersionThumb: View {
    @Environment(AppModel.self) private var model
    let document: WidgetDocument
    let version: WidgetVersion
    let isCurrent: Bool
    let isShown: Bool
    let pick: () -> Void
    @State private var output: ScriptEngine.Output?

    var body: some View {
        let families = version.spec.supportedFamilies
        let family: WidgetFamilyKind = families.contains(.medium) ? .medium : families.first ?? .medium
        let scale = 80 / family.previewSize.height
        Button(action: pick) {
            VStack(alignment: .leading, spacing: 5) {
                ZStack {
                    if let output {
                        WidgetPicture(spec: output.spec, family: family, context: output.context).scaleEffect(scale).allowsHitTesting(false)
                    }
                }
                .frame(width: family.previewSize.width * scale, height: 80)
                .shadow(color: .black.opacity(0.14), radius: 3, y: 1)
                .overlay { if isShown { RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Theme.accent, lineWidth: 2.5).padding(-3) } }
                Text(isCurrent ? "Current" : version.createdAt.formatted(.relative(presentation: .named)))
                    .font(Theme.small).foregroundStyle(isShown ? Theme.accent : Theme.secondary).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(version.note ?? "Design change")
        .accessibilityLabel("Version from \(version.createdAt.formatted(date: .abbreviated, time: .shortened)). \(version.note ?? "")")
        .accessibilityAddTraits(isShown ? .isSelected : [])
        .task { output = await model.render(WidgetInstance(document: document), spec: version.spec) }
    }
}

/// Specs come from agents and other people, so no command runs until the user has seen and allowed
/// that exact text. One at a time, and Allow works only once its end has been on screen.
struct PermissionCard: View {
    @Environment(AppModel.self) private var model
    let document: WidgetDocument

    var body: some View {
        let pending = model.pendingCommands(document)
        if let command = pending.first {
            // What was read belongs to this widget and this text: any other starts from nothing.
            CommandReview(document: document, command: command, count: pending.count).id([Data(document.id.uuidString.utf8), Data(command.utf8)])
        }
    }
}

private struct CommandReview: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    let document: WidgetDocument
    let command: String
    let count: Int
    @State private var showsCommand = false
    @State private var isDeclined = false
    @State private var sawEnd = false
    @State private var textHeight: CGFloat = 0
    private let maxHeight: CGFloat = 170

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isDeclined {
                HStack {
                    Text("“\(document.spec.name)” isn't allowed to run its command, so it has nothing to show.").lineLimit(2)
                    Spacer()
                    Button("Review") { isDeclined = false }.buttonStyle(.soft)
                }
            } else {
                question
                if showsCommand { text }
                buttons
            }
        }
        .padding(16)
        .background(Theme.warning.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var question: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "hand.raised.fill").font(.system(size: 20)).foregroundStyle(Theme.warning).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text("Let “\(document.spec.name)” run a command on your Mac?\(count > 1 ? " (\(count) to review)" : "")").font(Theme.section).lineLimit(2)
                if let purpose = document.spec.dataSources.first(where: { $0.command.utf8.elementsEqual(command.utf8) && !$0.purpose.isEmpty })?.purpose {
                    Text("The widget says: “\(purpose)”. W1dget can't check that.").lineLimit(3).help(purpose)
                } else {
                    Text("The widget doesn't say what it's for.").foregroundStyle(Theme.warning)
                }
                Text(showsCommand
                    ? "It can do anything you can, and runs \(schedule). Allowing covers exactly this text, in any of your widgets, with the options you set. Take it back any time in Settings."
                    : "A command can do anything you can: read or change files, and go online. It runs \(schedule), also while this window is closed.")
                    .foregroundStyle(Theme.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView {
                CodeBlock(text: CommandApprovals.readable(command))
                    .background { GeometryReader { geo in
                        let frame = geo.frame(in: .named("command"))
                        Color.clear
                            .onChange(of: frame.height, initial: true) { textHeight = frame.height }
                            .onChange(of: frame.maxY, initial: true) { if frame.height > 0, frame.maxY <= maxHeight + 8 { sawEnd = true } }
                    } }
            }
            .coordinateSpace(name: "command")
            .scrollIndicators(.visible)
            .frame(height: min(maxHeight, max(40, textHeight)))
            // Always one line, so that Allow doesn't move away from the pointer as it becomes available.
            if sawEnd {
                Label("That's the whole command.", systemImage: "checkmark").foregroundStyle(Theme.secondary)
            } else if voiceOver {
                // VoiceOver reads the text without scrolling it, so there the user says when it's done.
                Button("I've heard the whole command") { sawEnd = true }.buttonStyle(.plainLink)
            } else {
                Label("Scroll to the end to allow it.", systemImage: "arrow.down").foregroundStyle(Theme.warning)
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            Button("Delete widget…") { model.pendingDeletion = document }.buttonStyle(.plainLink(Theme.danger))
            Spacer()
            Button("Don't allow") { isDeclined = true; showsCommand = false }.buttonStyle(.soft)
            if showsCommand {
                Button("Allow") { model.approve([command], for: document) }.buttonStyle(.soft(.main)).disabled(!sawEnd)
            } else {
                Button("See the command") { showsCommand = true }.buttonStyle(.soft(.main))
            }
        }
    }

    private var schedule: String {
        document.spec.effectiveLiveSeconds.map { "every \($0 == 1 ? "second" : "\($0) seconds")" }
            ?? "every \(Interval.name(minutes: document.spec.effectiveRefreshMinutes))"
    }
}

enum Interval {
    static func name(minutes: Int) -> String {
        minutes % 1440 == 0 ? (minutes == 1440 ? "day" : "\(minutes / 1440) days")
            : minutes % 60 == 0 ? (minutes == 60 ? "hour" : "\(minutes / 60) hours") : "\(minutes) minutes"
    }
}
