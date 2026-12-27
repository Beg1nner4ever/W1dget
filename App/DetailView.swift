import AppKit
import ImageIO
import SwiftUI
import W1dgetKit

/// One widget at its real size, with everything about it alongside.
struct DetailView: View {
    @Environment(AppModel.self) private var model
    let document: WidgetDocument
    @State private var output: ScriptEngine.Output?
    @State private var family: WidgetFamilyKind = .medium
    @AppStorage("detailTab") private var tab: DetailTab = .data

    private var instance: WidgetInstance { model.selectedInstance ?? WidgetInstance(document: document) }
    private var spec: WidgetSpec { model.previewVersion?.spec ?? document.spec }
    private var families: [WidgetFamilyKind] {
        let supported = spec.supportedFamilies
        return supported.isEmpty ? WidgetFamilyKind.allCases : supported
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ApprovalNotice(document: document)
                WidgetCanvas(output: output, family: family, isOldVersion: model.previewVersion != nil, instance: instance)
                controls
            }
            Theme.border.frame(width: 1)
            VStack(spacing: 0) {
                Segments(label: "Section", options: DetailTab.allCases.map { ($0, $0.rawValue) }, selection: $tab).padding(14)
                Group {
                    switch tab {
                    case .data: DataPane(document: document, context: output?.context)
                    case .setup: SetupPane(document: document)
                    case .history: HistoryPane(document: document)
                    case .code: CodePane(document: document)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .frame(width: 340)
        }
        .task(id: RenderKey(spec: spec, revision: model.revision, variant: instance.variant)) {
            output = await model.render(instance, spec: spec)
        }
        .onAppear { keepFamilyValid() }
        .onChange(of: families) { keepFamilyValid() }
        .onExitCommand { if model.previewVersion != nil { model.previewVersion = nil } else { model.selection = nil } }
    }

    private func keepFamilyValid() {
        if !families.contains(family) { family = families.first ?? .medium }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            if let version = model.previewVersion {
                Text("version from \(version.createdAt.formatted(date: .abbreviated, time: .shortened))").foregroundStyle(Theme.muted)
                Spacer()
                Button("cancel") { model.previewVersion = nil }.buttonStyle(.bracket)
                Button("use this version") { model.restore(version, in: document) }.buttonStyle(.bracket(.primary))
            } else {
                Segments(label: "Size", options: families.map { ($0, $0.displayName.lowercased()) }, selection: $family)
                    .frame(maxWidth: 360)
                Spacer()
                if !document.variants.isEmpty {
                    @Bindable var model = model
                    Picker("Variant", selection: $model.variantID) {
                        Text("default").tag(UUID?.none)
                        ForEach(document.variants) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                let busy = model.fetching[instance.id] != nil
                Button(busy ? "refreshing" : "refresh") { model.fetch(instance.id) }
                    .buttonStyle(.bracket)
                    .disabled(busy || document.spec.dataSources.isEmpty)
                    .help("Get fresh data (⌘R)")
            }
        }
        .padding(14)
        .overlay(alignment: .top) { Theme.border.frame(height: 1) }
    }
}

enum DetailTab: String, CaseIterable { case data, setup, history, code }

struct WidgetCanvas: View {
    @Environment(AppModel.self) private var model
    let output: ScriptEngine.Output?
    let family: WidgetFamilyKind
    let isOldVersion: Bool
    let instance: WidgetInstance
    @AppStorage("onWallpaper") private var onWallpaper = true
    @AppStorage("previewDark") private var preview: PreviewMode = .system
    @State private var wallpaper: NSImage?

    enum PreviewMode: String { case system, light, dark
        var next: Self { switch self { case .system: .light; case .light: .dark; case .dark: .system } }
        var symbol: String { switch self { case .system: "circle.lefthalf.filled"; case .light: "sun.max"; case .dark: "moon" } }
        var title: String { switch self { case .system: "the Mac's mode"; case .light: "light mode"; case .dark: "dark mode" } }
        var scheme: ColorScheme? { switch self { case .system: nil; case .light: .light; case .dark: .dark } }
    }

    var body: some View {
        GeometryReader { geo in
            let size = family.previewSize
            let scale = max(0.3, min(1, (geo.size.width - 64) / size.width, (geo.size.height - 64) / size.height))
            ZStack {
                if onWallpaper, let wallpaper {
                    // Clipping hides the overflow but still lets it take clicks, which covered the
                    // allow button above.
                    Color.clear.overlay { Image(nsImage: wallpaper).resizable().scaledToFill() }.clipped().allowsHitTesting(false)
                } else {
                    DotGrid()
                }
                if let output {
                    SpecPreview(spec: output.spec, family: family, context: output.context)
                        .modifier(Scheme(scheme: preview.scheme))
                        // Buttons work here as on the desktop, but not on an old version.
                        .environment(\.specActionButton, isOldVersion ? nil : buttons)
                        .shadow(color: .black.opacity(0.25), radius: 16, y: 7)
                        .scaleEffect(scale)
                        .frame(width: size.width * scale, height: size.height * scale)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 6) {
                canvasButton(preview.symbol, "Showing \(preview.title)") { preview = preview.next }
                if wallpaper != nil { canvasButton(onWallpaper ? "photo.fill" : "photo", "Show on your wallpaper") { onWallpaper.toggle() } }
            }
            .padding(12)
        }
        .task { wallpaper = await Wallpaper.load() }
    }

    private struct Scheme: ViewModifier {
        let scheme: ColorScheme?
        func body(content: Content) -> some View {
            if let scheme { content.environment(\.colorScheme, scheme) } else { content }
        }
    }

    private func canvasButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 28, height: 28)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.small))
                .overlay(RoundedRectangle(cornerRadius: Theme.small).strokeBorder(Theme.border))
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    private var buttons: SpecActionButtonMaker {
        let model = model, instance = instance
        return SpecActionButtonMaker { action, label in
            AnyView(Button { model.perform(action, for: instance) } label: { label }.buttonStyle(.plain))
        }
    }
}

struct DotGrid: View {
    var body: some View {
        Canvas { ctx, size in
            for y in stride(from: 9.0, to: size.height, by: 18) {
                for x in stride(from: 9.0, to: size.width, by: 18) {
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5)), with: .color(Theme.borderStrong))
                }
            }
        }
        .background(Theme.bg)
        .accessibilityHidden(true)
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

/// Specs come from agents, so no command runs until the user has read and allowed that exact text.
struct ApprovalNotice: View {
    @Environment(AppModel.self) private var model
    let document: WidgetDocument
    @State private var textHeight: CGFloat = 0
    private let maxHeight: CGFloat = 300

    var body: some View {
        let pending = model.pendingCommands(document)
        if !pending.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(pending.count == 1 ? "This widget wants to run a command on your Mac" : "This widget wants to run \(pending.count) commands on your Mac")
                    .font(Theme.font(13, .semibold))
                Text("It runs as you, on every refresh, in the background. Allow it only if you know what it does.")
                    .foregroundStyle(Theme.muted)
                ScrollView {
                    VStack(spacing: 8) { ForEach(pending, id: \.self) { CodeBlock(text: $0) } }
                        .background { GeometryReader { geo in
                            Color.clear.onChange(of: geo.size.height, initial: true) { textHeight = $1 }
                        } }
                }
                .frame(maxHeight: maxHeight)
                .fixedSize(horizontal: false, vertical: true)
                if textHeight > maxHeight {
                    // Scroll bars are hidden by default; never let the end of a command go unnoticed.
                    Label("There is more. Scroll to read all of it.", systemImage: "arrow.down")
                        .foregroundStyle(Theme.warning)
                }
                Button(pending.count == 1 ? "allow this command" : "allow these commands") { model.approve(pending, for: document) }
                    .buttonStyle(.bracket(.primary))
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface)
            .overlay(alignment: .leading) { Theme.warning.frame(width: 3) }
            .overlay(alignment: .bottom) { Theme.border.frame(height: 1) }
        }
    }
}
