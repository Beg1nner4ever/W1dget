import AppKit
import WebKit
import W1dgetCore

@MainActor
final class WidgetPanelController: NSObject {
    private let store: WidgetStore
    private var record: WidgetRecord
    private let panel: NSPanel
    private let webView: WidgetWebView
    private var refreshTimer: Timer?

    init(record: WidgetRecord, store: WidgetStore, fallbackOffset: Int) {
        self.record = record
        self.store = store

        let size = record.state.size ?? record.manifest.size
        let frame = WidgetPanelController.frame(for: record, size: size, fallbackOffset: fallbackOffset)

        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false

        self.webView = WidgetWebView(frame: NSRect(origin: .zero, size: frame.size), configuration: configuration)
        self.webView.allowsMagnification = false
        self.webView.setValue(false, forKey: "drawsBackground")

        self.panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .resizable],
            backing: .buffered,
            defer: false
        )

        super.init()

        panel.delegate = self
        panel.contentView = webView
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.title = record.manifest.name

        webView.navigationDelegate = self
        reload()
        scheduleRefresh()
    }

    var widgetID: String {
        record.id
    }

    func update(record: WidgetRecord) {
        self.record = record
        reload()
    }

    func show() {
        panel.orderFrontRegardless()
        persistFrame(isVisible: true)
    }

    func hide() {
        panel.orderOut(nil)
        persistFrame(isVisible: false)
    }

    func close() {
        refreshTimer?.invalidate()
        persistFrame(isVisible: false)
        panel.close()
    }

    func reload() {
        webView.loadFileURL(record.entryURL, allowingReadAccessTo: record.bundleURL)
    }

    func ensureOnVisibleScreen() {
        let visibleFrames = NSScreen.screens.map(\.visibleFrame)
        guard !visibleFrames.contains(where: { $0.intersects(panel.frame) }) else {
            return
        }

        let targetFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var frame = panel.frame
        frame.origin.x = targetFrame.maxX - frame.width - 32
        frame.origin.y = targetFrame.maxY - frame.height - 32
        panel.setFrame(frame, display: true)
        persistFrame(isVisible: true)
    }

    private func scheduleRefresh() {
        guard let refreshSeconds = record.manifest.refreshSeconds, refreshSeconds > 0 else {
            return
        }

        refreshTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(refreshSeconds), repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.reload()
            }
        }
    }

    private func persistFrame(isVisible: Bool) {
        let frame = panel.frame
        let screenID = panel.screen?.stableID
        _ = try? store.updateState(id: record.id) { state in
            state.isVisible = isVisible
            state.position = WidgetPosition(x: frame.origin.x, y: frame.origin.y)
            state.size = WidgetSize(width: frame.width, height: frame.height)
            state.screenID = screenID
        }
    }

    private static func frame(for record: WidgetRecord, size: WidgetSize, fallbackOffset: Int) -> NSRect {
        let width = max(180, size.width)
        let height = max(140, size.height)

        if let position = record.state.position {
            return NSRect(x: position.x, y: position.y, width: width, height: height)
        }

        let visibleFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSRect(
            x: visibleFrame.maxX - width - 32 - Double(fallbackOffset * 24),
            y: visibleFrame.maxY - height - 32 - Double(fallbackOffset * 24),
            width: width,
            height: height
        )
    }
}

extension WidgetPanelController: NSWindowDelegate {
    func windowDidMove(_ notification: Notification) {
        persistFrame(isVisible: true)
    }

    func windowDidResize(_ notification: Notification) {
        persistFrame(isVisible: true)
    }
}

extension WidgetPanelController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard navigationAction.navigationType == .linkActivated else {
            return .allow
        }

        if let url = navigationAction.request.url {
            NSWorkspace.shared.open(url)
        }
        return .cancel
    }
}

final class WidgetWebView: WKWebView {
    override var mouseDownCanMoveWindow: Bool {
        true
    }
}

private extension NSScreen {
    var stableID: String? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")].map { "\($0)" }
    }
}
