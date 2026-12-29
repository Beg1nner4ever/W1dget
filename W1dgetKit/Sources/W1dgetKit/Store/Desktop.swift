import Foundation

/// What a W1dget on the desktop shows when nobody picked a widget in its Edit panel.
///
/// macOS keeps the Edit panel's choice to itself, so the app can't set it. It can decide what a
/// place without a choice shows: one widget for each kind and size, kept until the user changes it.
/// Every fact is its own small file, because the app and the extension write at the same time.
public extension SpecStore {
    private var desktopDirectory: URL { root.appendingPathComponent("desktop", isDirectory: true) }

    private func slot(_ family: WidgetFamilyKind, live: Bool) -> String { "\(live ? "live-" : "")\(family.rawValue)" }

    func setDesktopChoice(_ id: UUID, family: WidgetFamilyKind, live: Bool) {
        try? FileManager.default.createDirectory(at: desktopDirectory, withIntermediateDirectories: true)
        try? Data(id.uuidString.utf8).write(to: desktopDirectory.appendingPathComponent("\(slot(family, live: live)).choice"), options: .atomic)
    }

    /// The widget for a place without a choice of its own. The first answer is kept, so editing
    /// another widget doesn't swap what is on the desktop.
    func desktopChoice(family: WidgetFamilyKind, live: Bool) -> WidgetInstance? {
        let saved = try? String(contentsOf: desktopDirectory.appendingPathComponent("\(slot(family, live: live)).choice"), encoding: .utf8)
        if let instance = saved.flatMap(UUID.init(uuidString:)).flatMap({ instance($0) }),
           (instance.spec.effectiveLiveSeconds != nil) == live { return instance }
        let candidates = list().filter { ($0.spec.effectiveLiveSeconds != nil) == live }
        guard let first = candidates.first(where: { $0.spec.supportedFamilies.contains(family) }) ?? candidates.first else { return nil }
        setDesktopChoice(first.id, family: family, live: live)
        return WidgetInstance(document: first)
    }

    /// The extension notes each place it draws, and what was picked there, if anything.
    func noteDrawn(family: WidgetFamilyKind, live: Bool, picked: UUID?) {
        try? FileManager.default.createDirectory(at: desktopDirectory, withIntermediateDirectories: true)
        try? Data().write(to: desktopDirectory.appendingPathComponent("\(slot(family, live: live)).\(picked?.uuidString ?? "none").drawn"), options: .atomic)
    }

    /// Whether one of the `placed` W1dgets of this kind and size shows `desktopChoice`, so changing
    /// that changes the desktop. Notes about places that are gone stay behind, so only the latest count.
    func followsDesktopChoice(family: WidgetFamilyKind, live: Bool, placed: Int) -> Bool {
        let prefix = slot(family, live: live) + "."
        let notes = ((try? FileManager.default.contentsOfDirectory(at: desktopDirectory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.pathExtension == "drawn" && $0.lastPathComponent.hasPrefix(prefix) }
            .map { (name: $0.lastPathComponent, date: (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) }
            .sorted { $0.date > $1.date }
        return notes.prefix(placed).contains { $0.name == prefix + "none.drawn" }
    }
}
