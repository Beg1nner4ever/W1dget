#if DEBUG
import AppKit
import SwiftUI
import W1dgetKit

/// `w1dget://debug/...` drives a debug build from a script and has it draw its own windows, which
/// also works on a Mac nobody is looking at. Release builds don't contain this.
extension AppModel {
    func openDebugLink(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String { items.first { $0.name == name }?.value ?? "" }
        switch url.lastPathComponent {
        case "home": place = .widgets
        case "gallery": place = .gallery
        case "open": selection = documents.first { $0.spec.name == value("name") }?.id
        case "add": if let item = GalleryItem.all.first(where: { $0.id == value("id") }) { ShownSize.set(item.size, for: add(item.spec, note: "Added from the gallery").id) }
        case "favorite": if let doc = documents.first(where: { $0.spec.name == value("name") }) { toggleFavorite(doc) }
        case "look": UserDefaults.standard.set(value("to"), forKey: AppLook.key); AppLook.current.apply()
        case "developer": UserDefaults.standard.set(value("on") == "1", forKey: DeveloperMode.key)
        case "agent": if let agent = LocalAgent(rawValue: value("name")) { maker.preferred = agent }
        case "connect": connectReason = value("why") == "making" ? .making : .any; showsConnect = true
        case "access": updateSettings { $0.mcpEnabled = value("on") != "0" }
        case "welcome": showsWelcome = value("on") != "0"
        case "settingsPage": settingsPage = SettingsPage(rawValue: value("name")) ?? .general
        case "place": placing = selected
        case "dismiss": showsConnect = false; placing = nil; history = nil; imports = []
        case "history": history = selected
        case "import": openFile(URL(fileURLWithPath: value("path")))
        case "accept": if let item = imports.first { add(item.spec, note: "Opened from a file"); imports = [] }
        case "stop": maker.jobs.last.map { maker.stop($0.id) }
        case "whenSaved":
            Task {
                while maker.jobs.last?.hasSaved == false { try? await Task.sleep(for: .milliseconds(100)) }
                if value("do") == "quit" { NSApp.terminate(nil) } else { maker.jobs.last.map { maker.stop($0.id) } }
            }
        case "ask":
            LocalAgent.allCases.forEach { UserDefaults.standard.set(true, forKey: AppModel.agreement($0)) }
            ask(value("text"), changing: selection) {}
        case "size": NSApp.windows.first { $0.title != "" }?.setContentSize(NSSize(width: Double(value("w")) ?? 1120, height: Double(value("h")) ?? 740))
        case "fullscreen": NSApp.windows.first { $0.title != "" }?.toggleFullScreen(nil)
        case "frames":
            // Where every split view and hosting view really is, to find content larger than its window.
            func dump(_ view: NSView, _ depth: Int) {
                if depth < 9 { print(String(repeating: " ", count: depth) + "\(type(of: view)) \(view.frame)".prefix(170)) }
                if depth < 9 { view.subviews.forEach { dump($0, depth + 1) } }
            }
            for window in NSApp.windows where window.isVisible && window.frame.width > 200 { print(window.frame); window.contentView.map { dump($0.superview ?? $0, 0) } }
            fflush(stdout)
        case "click", "scroll":
            // Allowing a command is up to the user, so never click while one is waiting on screen.
            if url.lastPathComponent == "click", let selected, !pendingCommands(selected).isEmpty { return print("a command is waiting: not clicking") }
            // Points from the top left of the window in a snapshot; `w` picks the window.
            let windows = NSApp.windows.filter { $0.isVisible && $0.frame.width > 200 }
            guard let window = windows[safe: Int(value("w")) ?? 0], let x = Double(value("x")), let y = Double(value("y")) else { return }
            let point = NSPoint(x: x, y: window.frame.height - y)
            if url.lastPathComponent == "scroll" {
                var view = window.contentView?.superview?.hitTest(point)
                while let current = view, !(current is NSScrollView) { view = current.superview }
                guard let scroll = view as? NSScrollView, let document = scroll.documentView else { return print("nothing to scroll") }
                scroll.contentView.scroll(to: NSPoint(x: 0, y: document.isFlipped ? document.frame.height - scroll.contentView.bounds.height : 0))
                scroll.reflectScrolledClipView(scroll.contentView)
            } else {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
                    NSApp.postEvent(event, atStart: false)
                }
            }
        case "settings":
            guard let menu = NSApp.mainMenu?.items.first?.submenu, let index = menu.items.firstIndex(where: { $0.keyEquivalent == "," }) else { return }
            menu.performActionForItem(at: index)
        case "snapshot":
            for (index, window) in NSApp.windows.filter({ $0.isVisible && $0.frame.width > 200 }).enumerated() {
                guard let view = window.contentView?.superview, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(value("to"))-\(index).png"))
            }
        default: break
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
#endif
