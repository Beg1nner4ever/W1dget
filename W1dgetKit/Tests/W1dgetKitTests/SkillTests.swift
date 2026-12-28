import AppKit
import Foundation
import Testing
@testable import W1dgetKit

@Suite struct SkillTests {
    private func server() -> WidgetMCPServer {
        WidgetMCPServer(store: SpecStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
    }

    @Test func compactSchemasKeepValidationRules() throws {
        let full = SpecSchema.json
        let compact = SpecSchema.compact(full)
        func check(_ original: [String: Any], _ short: [String: Any]) throws {
            #expect(Set(original.keys).subtracting(["description"]) == Set(short.keys))
            for (key, value) in short {
                if let nested = value as? [String: Any] {
                    try check(#require(original[key] as? [String: Any]), nested)
                } else {
                    #expect((value as? NSObject)?.isEqual(original[key]) == true)
                }
            }
        }
        try check(full, compact)
        #expect(WidgetMCPServer.encode(compact).count * 2 < WidgetMCPServer.encode(full).count)
    }

    @Test func guideIsSmallDiscoverableAndBackwardCompatible() async throws {
        let server = server()
        defer { try? FileManager.default.removeItem(at: server.store.root) }
        let core = try await server.callTool("get_design_guide", [:])
        let text = try #require(core.content.first?["text"] as? String)
        #expect(text == DesignGuide.text)
        #expect(text.count < 3300)
        for topic in DesignGuide.Topic.allCases {
            #expect(topic == .core || text.contains(topic.rawValue))
            let section = try await server.callTool("get_design_guide", ["topic": topic.rawValue])
            let body = try #require(section.content.first?["text"] as? String)
            #expect(!body.isEmpty)
            if topic != .core { #expect(body != text) }
        }
        let index = try DesignGuide.read(.examples)
        for file in GalleryTests.files {
            let id = file.deletingPathExtension().lastPathComponent
            #expect(index.contains("\(id) — "))
            let example = try await server.callTool("get_design_guide", ["example": id])
            let raw = try #require(example.content.first?["text"] as? String)
            let spec = try WidgetMCPServer.validatedSpec(json: raw)
            #expect(spec == (try JSONDecoder().decode(WidgetSpec.self, from: Data(contentsOf: file))))
        }
        for args in [["topic": "bad"], ["example": "../catalog"], ["example": "catalog"]] {
            await #expect(throws: WidgetMCPServer.ToolError.self) {
                try await server.callTool("get_design_guide", args)
            }
        }
    }

    @Test @MainActor func galleryStaysQuiet() throws {
        // Exercise real loaded and offline layouts without a network or a command.
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let hours: [JSONValue] = (1...6).map { i in
            .object(["end": .number((now.timeIntervalSince1970 + Double(i * 3600)) * 1000), "chance": .number(50)])
        }
        let city: JSONValue = .object(["name": .string("London"), "zone": .string("Europe/London")])
        let events: JSONValue = .array([.object(["url": .string("https://example.org"), "time": .number(1_800_000_000_000),
            "place": .string("Offshore"), "lat": .number(10), "lon": .number(20), "mag": .number(4)])])
        let examples: [String: [String: JSONValue]] = [
            "rain": ["source0": .object(["city": .string("London"), "zone": .string("Europe/London"), "hours": .array(hours)])],
            "quakes": ["source0": .object(["events": events])],
            "clocks": ["source0": city, "source1": city, "source2": city],
            "storage": ["mac": .object(["total": .number(500), "free": .number(120)])],
            "battery": ["mac": .object(["level": .number(78), "status": .string("discharging"), "remaining": .string("4:12")])]
        ]
        for file in GalleryTests.files {
            let key = file.deletingPathExtension().lastPathComponent
            let spec = try JSONDecoder().decode(WidgetSpec.self, from: Data(contentsOf: file))
            for values in [[:]] + (examples[key].map { [$0] } ?? []) {
                let context = DataContext(values: values).withState(defaults: spec.state, stored: nil).withParameters(spec.parameterValues())
                let output = ScriptEngine.apply(spec, context: context, now: now)
                #expect(output.context.errors.isEmpty, "\(key): \(output.context.errors)")
                let tips = LayoutCheck.advice(in: output.spec, context: output.context)
                #expect(tips.isEmpty, "\(key): \(tips)")
            }
        }
    }

    @Test @MainActor func renderExamplesInTheGuideRunAndFit() throws {
        let context = DataContext(values: [
            "state": .object(["cups": .number(5)]),
            "feed": .object(["stories": .array(Array(repeating: .object(["title": .string("A headline"),
                "objectID": .string("123")]), count: 6))])
        ])
        for topic in [DesignGuide.Topic.core, .scripts, .time] {
            let body = try DesignGuide.read(topic)
            let start = try #require(body.range(of: "function render(")?.lowerBound)
            let lines = body[start...].split(separator: "\n")
            let end = try #require(lines.firstIndex { $0.trimmingCharacters(in: .whitespaces) == "}" })
            let script = lines[...end].joined(separator: "\n")
            let spec = WidgetSpec(name: "Example", layouts: [], script: script)
            let output = ScriptEngine.apply(spec, context: context, now: Date(timeIntervalSince1970: 1_800_000_000))
            #expect(output.context.errors.isEmpty, "\(topic): \(output.context.errors)")
            #expect(output.spec.layouts.count == 2)
            #expect(LayoutCheck.overflows(in: output.spec, context: output.context).isEmpty)
        }
    }

    @Test @MainActor func contrastChecksRespectAppearanceAndNestedSurfaces() {
        var spec = WidgetSpec(name: "Read", layouts: [], script: """
        function render() {return <vstack backgroundColor="white" backgroundColorDark="black">
          <text color="black" colorDark="#121212">New mail</text>
        </vstack>}
        """, families: [.small])
        spec.background = Background(style: .solid, colors: ["#222"], colorsDark: ["#eee"])
        let output = ScriptEngine.apply(spec, context: .empty)
        #expect(output.context.errors.isEmpty)
        var rendered = output.spec
        let tips = LayoutCheck.advice(in: rendered, context: output.context)
        #expect(tips.count == 1 && tips[0].contains("dark mode"))
        rendered.appearance = .light
        #expect(LayoutCheck.advice(in: rendered, context: output.context).isEmpty)
        rendered.appearance = .auto
        rendered.background = Background()
        rendered.layouts = [Layout(family: .small, root: "t", nodes: [Node(id: "t", kind: .text, text: "Unread", color: "white")])]
        let white = LayoutCheck.advice(in: rendered, context: .empty)
        #expect(white.count == 1 && white[0].contains("light mode"))
        rendered.layouts[0].nodes[0].color = "secondary"
        #expect(LayoutCheck.advice(in: rendered, context: .empty).isEmpty)
        rendered.background = Background(style: .solid, colors: ["#fff"])
        rendered.layouts[0].nodes[0].color = nil
        let unpaired = LayoutCheck.advice(in: rendered, context: .empty)
        #expect(unpaired.contains { $0.contains("dark mode") && $0.contains("contrast") })
        #expect(unpaired.contains { $0.contains("colorsDark") })
    }

    @Test @MainActor func ignoresHiddenUnreachableAndDecorativeNodes() {
        let layout = Layout(family: .small, root: "r", nodes: [
            Node(id: "r", kind: .zstack, children: ["art", "t", "hidden"]),
            Node(id: "art", kind: .shape, color: "black", width: 120, height: 120),
            Node(id: "t", kind: .text, text: "Today", color: "white"),
            Node(id: "hidden", kind: .button, when: "{{state.show}}", width: 20),
            Node(id: "unused", kind: .text, text: "Off", fontSize: 5)
        ])
        let spec = WidgetSpec(name: "Focus", appearance: .light, background: Background(style: .solid, colors: ["white"]), layouts: [layout])
        #expect(LayoutCheck.advice(in: spec, context: DataContext(values: ["state": .object(["show": .bool(false)])])).isEmpty)
    }

    @Test func helperReturnsCompactPreviewsAndAdviceTogether() async throws {
        final class Here {}
        let cli = Bundle(for: Here.self).bundleURL.deletingLastPathComponent().appendingPathComponent("w1dget")
        let spec = WidgetSpec(name: "Check", layouts: [Layout(family: .small, root: "text", nodes: [
            Node(id: "text", kind: .text, text: "Unread", fontSize: 8)
        ])])
        var request = Drawing.Request(spec: spec, context: .empty, families: [.small])
        request.both = true
        let result = try await Drawing.helper(cli).draw(request)
        #expect(result.overflows.isEmpty)
        #expect(result.advice.contains { $0.contains("10 pt") })
        let light = try #require(result.images["small-light"])
        let dark = try #require(result.images["small-dark"])
        #expect(light != dark)
        let bitmap = try #require(NSBitmapImageRep(data: light))
        #expect(bitmap.pixelsWide == 291 && bitmap.pixelsHigh == 291)
    }

    @Test func adviceDoesNotHideProblems() {
        let spec = WidgetSpec(name: "Check", layouts: [Layout(family: .small, root: "text", nodes: [
            Node(id: "text", kind: .text, text: "{{unknown.reading}}")
        ])])
        let report = WidgetMCPServer.dataReport(spec: spec, context: .empty, layoutProblems: ["too tall"], advice: ["try a larger font"])
        #expect(report.contains("Problems found"))
        #expect(report.contains("Layout doesn't fit"))
        #expect(report.hasSuffix("Design advice (optional):\n- try a larger font"))
    }

    @Test func adviceAndBothLooksTravelThroughTools() async throws {
        let server = server()
        defer { try? FileManager.default.removeItem(at: server.store.root) }
        let spec: [String: Any] = [
            "name": "Inbox", "background": ["style": "solid", "colors": ["white"]] as [String: Any],
            "script": """
            function render({family}) {return <vstack spacing={family==="small"?4:8}>
              <text fontSize={8} color="#eee">INBOX</text><text>3 messages</text>
              <button action={{type:"refresh"}}><symbol symbol="arrow.clockwise" width={22} height={22}/></button>
            </vstack>}
            """
        ]
        let create = try await server.callTool("create_widget", ["spec": spec])
        let id = try #require(server.store.list().first?.id.uuidString)
        let update = try await server.callTool("update_widget", ["id": id, "spec": spec])
        let preview = try await server.callTool("preview_widget", ["id": id, "appearance": "both"])
        for response in [create, update, preview] {
            #expect(!response.isError)
            let report = try #require(response.content.last?["text"] as? String)
            #expect(!report.contains("Problems found"))
            for tip in ["Design advice (optional)", "contrast", "10 pt", "28 × 28", "VoiceOver", "colorsDark", "repeats small", "widget name"] {
                #expect(report.contains(tip), "Missing \(tip) in \(report)")
            }
        }
        let images = preview.content.compactMap { $0["data"] as? String }
        #expect(images.count == 4)
        #expect(preview.content[0]["text"] as? String == "Small (small), light:")
        #expect(preview.content[3]["mimeType"] as? String == "image/png")
        #expect(preview.content[6]["text"] as? String == "Medium (medium), dark:")
        let single = try await server.callTool("preview_widget", ["id": id, "family": "small"])
        #expect(single.content.count == 3)
        var locked = spec
        locked["appearance"] = "dark"
        let one = try await server.callTool("preview_widget", ["spec": locked, "appearance": "both", "family": "small"])
        #expect(one.content.count == 3)
        #expect(one.content.first?["text"] as? String == "Small (small), locked dark:")
        let fixed: [String: Any] = [
            "name": "Poster", "background": ["style": "solid", "colors": ["black"]] as [String: Any],
            "script": "function render(){return <text color='white'>Hello</text>}"
        ]
        let shared = try await server.callTool("preview_widget", ["spec": fixed, "appearance": "both", "family": "small"])
        #expect(shared.content.count == 3)
        #expect(shared.content.first?["text"] as? String == "Small (small), light and dark (identical):")
    }
}
