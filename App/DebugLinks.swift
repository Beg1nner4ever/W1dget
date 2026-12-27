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
        case "look": UserDefaults.standard.set(value("to"), forKey: AppLook.key); AppLook.current.apply()
        case "developer": UserDefaults.standard.set(value("on") == "1", forKey: DeveloperMode.key)
        case "agent": if let agent = LocalAgent(rawValue: value("name")) { maker.preferred = agent }
        case "connect": showsConnect = true
        case "place": placing = selected
        case "dismiss": showsConnect = false; placing = nil; history = nil; imports = []
        case "history": history = selected
        case "import": openFile(URL(fileURLWithPath: value("path")))
        case "accept": if let item = imports.first { add(item.spec, note: "Opened from a file"); imports = [] }
        case "stop": maker.jobs.last.map { maker.stop($0.id) }
        case "ask":
            LocalAgent.allCases.forEach { UserDefaults.standard.set(true, forKey: AppModel.agreement($0)) }
            ask(value("text"), changing: selection) {}
        case "size": NSApp.windows.first { $0.title != "" }?.setContentSize(NSSize(width: Double(value("w")) ?? 1120, height: Double(value("h")) ?? 740))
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
#endif
