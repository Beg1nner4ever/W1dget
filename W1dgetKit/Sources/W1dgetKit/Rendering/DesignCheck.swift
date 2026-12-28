import SwiftUI

extension LayoutCheck {
    /// Suggestions only. Run after JSX expansion, in the same process as layout measurement.
    @MainActor
    static func advice(in spec: WidgetSpec, context: DataContext) -> [String] {
        var tips: [String] = []
        let background = spec.background
        var adaptiveInk = false
        // Compare visible trees, independent of generated ids and changes in scale.
        // Several sizes can legitimately share one offline or empty fallback.
        let loaded = spec.dataSources.allSatisfy { context.values[$0.id] != nil }
        var previous: [[Node]: String] = [:]
        for family in spec.supportedFamilies {
            guard let layout = spec.layout(for: family), layout.family == family else { continue }
            let check = DesignCheck(layout: layout, spec: spec, loaded: loaded)
            check.visit(layout.root, engine: TemplateEngine(context: context), surfaces: check.surfaces)
            adaptiveInk = adaptiveInk || check.adaptiveInk
            tips += check.tips
            if loaded, check.signature.count >= 3, check.textCount >= 2 {
                if let other = previous[check.signature] {
                    tips.append("\(family.rawValue) repeats \(other). Consider a different composition or add context in the larger size.")
                } else {
                    previous[check.signature] = family.rawValue
                }
            }
        }
        // A fixed poster palette can work in both modes. Flag an unpaired
        // surface when its text adapts independently, not just for being fixed.
        if adaptiveInk, spec.appearance == .auto, [.solid, .linear, .radial].contains(background.style),
           background.colorsDark.isEmpty, !background.colors.isEmpty {
            tips.insert("Consider background.colorsDark so the custom surface suits dark mode too.", at: 0)
        }
        return tips
    }
}

@MainActor
private final class DesignCheck {
    let layout: Layout
    let nodes: [String: Node]
    let name: String?
    let surfaces: [Surface]
    var signature: [Node] = []
    var textCount = 0
    var adaptiveInk = false
    var tips: [String] = []
    private var seen = Set<String>()

    init(layout: Layout, spec: WidgetSpec, loaded: Bool) {
        self.layout = layout
        nodes = layout.nodesByID
        name = loaded ? spec.name.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        surfaces = [ColorScheme.light, .dark].compactMap { scheme in
            if spec.appearance == .auto || (spec.appearance == .dark) == (scheme == .dark) {
                return Surface(background: spec.background, scheme: scheme)
            }
            return nil
        }
    }

    // One example per issue per size. Never quote source text or command output.
    private func suggest(_ key: String, _ node: Node, _ message: String) {
        guard seen.insert(key).inserted else { return }
        tips.append("\(layout.family.rawValue) · \(node.id): \(message)")
    }

    func visit(_ id: String, engine: TemplateEngine, surfaces: [Surface], depth: Int = 0) {
        guard depth < 32, signature.count < 1024, let node = nodes[id],
              engine.isTrue(node.when), node.opacity != 0 else { return }
        var mark = node
        mark.id = ""
        mark.children = node.children.map { _ in "" }
        mark.width = nil
        mark.height = nil
        mark.spacing = nil
        mark.padding = nil
        mark.fontSize = nil
        signature.append(mark)

        let priorTextCount = textCount
        let layers = surfaces.map { $0.behind(node, engine: engine) }
        let control = node.kind == .button || node.kind == .link
        if node.kind == .text || node.kind == .date || (control && node.children.isEmpty) {
            let text = engine.render(node.text).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty || node.kind == .date {
                if let name, textCount == 0, node.kind == .text, !text.hasSuffix("?"),
                   node.text?.contains("{{") == false, text.caseInsensitiveCompare(name) == .orderedSame {
                    suggest("title", node, "The first line repeats the widget name. Try leading with the answer.")
                }
                textCount += 1
                if layers.contains(where: \.usesWidgetBackground),
                   node.colorDark != nil || ["primary", "secondary", "accent"].contains(node.color?.lowercased() ?? "primary") {
                    adaptiveInk = true
                }
                if let pt = node.fontSize, pt < 10 {
                    suggest("type", node, "Text below 10 pt is hard to read. Try 11–13 pt and fewer words.")
                }
                for layer in layers where layer.faint(node, engine: engine) {
                    let mode = layer.scheme == .dark ? "dark" : "light"
                    suggest(mode, node, "Low text contrast in \(mode) mode. Try a stronger foreground or adjust the surface.")
                }
            }
        }
        if node.kind == .list {
            for (index, item) in engine.items(node.each).enumerated() {
                let row = engine.rebinding(item: item, index: index)
                for child in node.children { visit(child, engine: row, surfaces: layers, depth: depth + 1) }
            }
        } else if control || [.vstack, .hstack, .zstack].contains(node.kind) {
            for child in node.children { visit(child, engine: engine, surfaces: layers, depth: depth + 1) }
        }
        if control {
            if node.kind == .button, priorTextCount == textCount,
               engine.render(node.label).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                suggest("label", node, "Consider a button label describing the action for VoiceOver.")
            }
            if undersized(node, engine: engine) {
                suggest("target", node, "Try a click target at least 28 × 28 pt. Size the content inside the \(node.kind.rawValue).")
            }
        }
    }

    private func undersized(_ node: Node, engine: TemplateEngine) -> Bool {
        // The label gets the click, not the outer frame. Avoid guessing how much
        // flexible content will expand. Measure intrinsic text and icon labels.
        let label = node.children.count == 1 ? nodes[node.children[0]] ?? node : node
        if (label.width ?? 28) < 28 || (label.height ?? 28) < 28 { return true }
        guard label.width == nil || label.height == nil, !seen.contains("target"),
              [.text, .symbol].contains(label.kind) || (label.id == node.id && node.children.isEmpty) else { return false }
        let size = LayoutCheck.idealSize(of: label.id, nodes: layout.nodes,
                                        width: layout.family.previewSize.width - 32, context: engine.context)
        return (!label.fillWidth && size.width < 28) || (!label.fillHeight && size.height < 28)
    }
}

/// A contrast hint, not an accessibility certification. Check only unambiguous
/// opaque surfaces. Skip photos, overlaid art and composited groups.
private struct Surface {
    let scheme: ColorScheme
    var usesWidgetBackground = true
    private var environment = EnvironmentValues()
    private var colors: [Color.Resolved] = []

    init(background: Background, scheme: ColorScheme) {
        self.scheme = scheme
        environment.colorScheme = scheme
        let stops = scheme == .dark && !background.colorsDark.isEmpty ? background.colorsDark : background.colors
        switch background.style {
        case .system: colors = [Color(nsColor: .windowBackgroundColor).resolve(in: environment)]
        case .solid: colors = resolved(Array(stops.prefix(1)))
        case .linear, .radial: colors = resolved(stops)
        case .image: break
        }
    }

    private func resolved(_ stops: [String]) -> [Color.Resolved] {
        stops.compactMap { ColorParser.color($0)?.resolve(in: environment) }
    }

    func behind(_ node: Node, engine: TemplateEngine) -> Self {
        var result = self
        let dark = scheme == .dark
        if let gradient = dark ? node.gradientDark ?? node.gradient : node.gradient {
            result.usesWidgetBackground = false
            result.colors = resolved(gradient.map { engine.render($0) })
        } else if let fill = dark ? node.backgroundColorDark ?? node.backgroundColor : node.backgroundColor {
            result.usesWidgetBackground = false
            result.colors = resolved([engine.render(fill)])
        }
        if (node.kind == .zstack && node.children.count > 1) || (node.opacity ?? 1) < 1 {
            result.usesWidgetBackground = false
            result.colors = []
        }
        return result
    }

    func faint(_ node: Node, engine: TemplateEngine) -> Bool {
        guard !colors.isEmpty else { return false }
        let ink = scheme == .dark ? node.colorDark ?? node.color : node.color
        let foreground = (ColorParser.color(engine.render(ink)) ?? .primary).resolve(in: environment)
        return colors.allSatisfy { background in
            let bg = luminance(background)
            // System primary and secondary are translucent on macOS. Composite
            // in sRGB first, then compare the resulting linear luminances.
            func blend(_ ink: Float, _ base: Float) -> Float { base + foreground.opacity * (ink - base) }
            let fg = luminance(Color.Resolved(red: blend(foreground.red, background.red),
                                              green: blend(foreground.green, background.green),
                                              blue: blend(foreground.blue, background.blue)))
            return background.opacity == 1 && (max(bg, fg) + 0.05) / (min(bg, fg) + 0.05) < 3
        }
    }

    private func luminance(_ color: Color.Resolved) -> Float {
        0.2126 * color.linearRed + 0.7152 * color.linearGreen + 0.0722 * color.linearBlue
    }
}
