import AppKit
import ImageIO
import SwiftUI
import W1dgetKit

/// Pictures of widgets for the overviews, drawn by a helper so that the app stays small. The last
/// one of each is kept on disk: opening the window shows it at once, and a fresh one replaces it.
@MainActor
final class Pictures {
    struct Shown {
        var image: CGImage?
        var hasProblem = false
        /// Set when the widget has a running timer, which only a live view can show.
        var output: ScriptEngine.Output?
    }

    private struct Waiting {
        let key: String, order: PictureOrder, turn: Int
        let answer: CheckedContinuation<Shown?, Never>
    }

    private let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/w1dget-mcp")
    private let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(Bundle.main.bundleIdentifier ?? "W1dget", isDirectory: true).appendingPathComponent("pictures", isDirectory: true)
    private var waiting: [Waiting] = []
    private var isCollecting = false
    /// The latest order of each picture. An older one that finishes late, or one for a widget that is
    /// gone, must not leave its picture on disk.
    private var latest: [String: Int] = [:]
    private var turn = 0

    init() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    private func file(_ key: String) -> URL { folder.appendingPathComponent(key + ".png") }

    /// What it looked like last time.
    func last(_ key: String) -> CGImage? { (try? Data(contentsOf: file(key))).flatMap(Self.image) }

    /// Without the cache, which would keep every picture unpacked after it has left the screen.
    private static func image(_ png: Data) -> CGImage? {
        CGImageSourceCreateWithData(png as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, [kCGImageSourceShouldCache: false] as CFDictionary) }
    }

    /// Forgets widgets that no longer exist. Keys start with the widget's id.
    func keep(only ids: Set<UUID>) {
        forget { key in UUID(uuidString: String(key.prefix(36))).map { !ids.contains($0) } ?? false }
    }

    /// Forgets earlier versions of a widget that are no longer kept.
    func keep(versions: Set<UUID>, of id: UUID) {
        let start = Self.versions(of: id)
        forget { $0.hasPrefix(start) && !(UUID(uuidString: String($0.dropFirst(start.count).prefix(36))).map(versions.contains) ?? false) }
    }

    static func versions(of id: UUID) -> String { "\(id)-v" }

    private func forget(_ isGone: (String) -> Bool) {
        latest = latest.filter { !isGone($0.key) }
        for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where isGone(url.deletingPathExtension().lastPathComponent) { try? FileManager.default.removeItem(at: url) }
    }

    /// Orders placed in one go are drawn by one helper. Nil when it couldn't be drawn.
    func draw(_ key: String, _ order: PictureOrder) async -> Shown? {
        await withCheckedContinuation { answer in
            turn += 1
            latest[key] = turn
            waiting.append(Waiting(key: key, order: order, turn: turn, answer: answer))
            guard !isCollecting else { return }
            isCollecting = true
            Task { await work() }
        }
    }

    /// Each batch has a helper of its own: one slow website must not hold up the next page.
    private func work() async {
        // Let the other tiles of this page place theirs.
        try? await Task.sleep(for: .milliseconds(15))
        let batch = waiting
        waiting = []
        isCollecting = false
        var open = Set(batch.indices)
        for await picture in WidgetPicture.order(batch.map(\.order), from: helper) where open.remove(picture.index) != nil {
            let one = batch[picture.index]
            if let png = picture.png, latest[one.key] == one.turn {
                try? png.write(to: file(one.key), options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file(one.key).path)
            }
            one.answer.resume(returning: Shown(image: picture.png.flatMap(Self.image), hasProblem: picture.hasProblem, output: picture.output))
        }
        open.forEach { batch[$0].answer.resume(returning: nil) }
    }
}

/// One widget in an overview.
struct PictureView: View {
    let shown: Pictures.Shown?
    let family: WidgetFamilyKind
    var scale: CGFloat = 1

    var body: some View {
        let size = CGSize(width: family.previewSize.width * scale, height: family.previewSize.height * scale)
        Group {
            if let output = shown?.output {
                LiveWidget(spec: output.spec, family: family, context: output.context).scaleEffect(scale)
            } else if let image = shown?.image {
                Image(decorative: image, scale: 1).resizable().interpolation(.high)
            } else {
                RoundedRectangle(cornerRadius: WidgetFamilyKind.cornerRadius * scale, style: .continuous).fill(Theme.text.opacity(0.05))
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }
}
