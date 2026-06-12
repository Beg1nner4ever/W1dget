import AppKit
import Foundation
import WebKit
import W1dgetCore

@MainActor
final class WidgetPanelController: NSObject {
    let record: WidgetBundleRecord

    private let panel: NSPanel
    private let webView: WidgetWebView
    private var refreshTimer: Timer?

    init(record: WidgetBundleRecord, fallbackOffset: Int) {
        self.record = record

        let width = max(180, record.manifest.size.width)
        let height = max(140, record.manifest.size.height)
        let origin = WidgetPanelController.origin(for: record, fallbackOffset: fallbackOffset, width: width, height: height)

        let configuration = WKWebViewConfiguration()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true

        self.webView = WidgetWebView(frame: NSRect(x: 0, y: 0, width: width, height: height), configuration: configuration)
        self.webView.allowsMagnification = false
        self.webView.setValue(false, forKey: "drawsBackground")

        self.panel = NSPanel(
            contentRect: NSRect(x: origin.x, y: origin.y, width: width, height: height),
            styleMask: [.borderless, .resizable],
            backing: .buffered,
            defer: false
        )

        super.init()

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

    func show() {
        panel.orderFrontRegardless()
    }

    func hide() {
        panel.orderOut(nil)
    }

    func close() {
        refreshTimer?.invalidate()
        panel.close()
    }

    func reload() {
        webView.loadFileURL(record.entryURL, allowingReadAccessTo: record.bundleURL)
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

    private static func origin(for record: WidgetBundleRecord, fallbackOffset: Int, width: Double, height: Double) -> NSPoint {
        if let position = record.manifest.position {
            return NSPoint(x: position.x, y: position.y)
        }

        let visibleFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(
            x: visibleFrame.maxX - width - 32 - Double(fallbackOffset * 24),
            y: visibleFrame.maxY - height - 32 - Double(fallbackOffset * 24)
        )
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
