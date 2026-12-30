import AppKit
import Foundation
import Testing
@testable import W1dgetKit

/// Counts command runs; `delay` makes a run overlap with what the test does next.
private actor Runs {
    private(set) var commands: [String] = []
    var fails = false
    func add(_ c: String) -> Int { commands.append(c); return commands.count }
    func setFails(_ value: Bool) { fails = value }
}

@MainActor
private final class Harness {
    let store: SpecStore
    let approvals: CommandApprovals
    let runs = Runs()
    var reloads: [WidgetEngine.Reload] = []
    var paused = false
    private(set) var engine: WidgetEngine!

    init(delay: Duration = .zero) {
        store = SpecStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("w1dget-\(UUID().uuidString)"))
        approvals = CommandApprovals(defaults: UserDefaults(suiteName: "w1dget-tests-\(UUID().uuidString)")!)
        let runs = runs, approvals = approvals
        let resolver = DataResolver(secrets: SecretStore(backend: nil), runCommand: { command, _ in
            guard approvals.isApproved(command) else { return .failure(CommandError.notApproved) }
            let n = await runs.add(command)
            try? await Task.sleep(for: delay)
            return await runs.fails ? .failure(CommandError.failed(1, "no")) : .success(.number(Double(n)))
        })
        // Port 0 is refused, so tests never open a server unless they set one.
        try! store.saveSettings(ServiceSettings(mcpEnabled: false))
        engine = WidgetEngine(store: store, approvals: approvals, resolver: resolver, isPaused: { [weak self] in self?.paused ?? true }) { [weak self] in
            self?.reloads.append($0)
        }
    }

    func add(command: String = "echo", approve: Bool = true, live: Int = 0) throws -> WidgetDocument {
        if approve { approvals.approve(command) }
        let doc = WidgetDocument(prompts: [], spec: WidgetSpec(
            name: "T", liveSeconds: live, dataSources: [DataSource(id: "c", url: "", command: command)],
            layouts: [], script: "function render() { return null }"
        ))
        try store.save(doc)
        return doc
    }

    func until(_ what: String, seconds: Double = 5, _ condition: () async -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("timed out waiting for \(what)")
    }
}

@Suite @MainActor struct ServiceTests {
    @Test func runsDueCommandsWithoutTheApp() async throws {
        let h = Harness()
        let doc = try h.add()
        h.engine.start(); defer { h.engine.stop() }
        await h.until("a result") { h.store.loadCommandResults(doc.id)?.values["c"] == .number(1) }
        #expect(!h.reloads.isEmpty)
        #expect(h.engine.nextRun(of: WidgetInstance(document: doc))!.timeIntervalSinceNow > 14 * 60)
    }

    @Test func neverRunsUnapprovedCommands() async throws {
        let h = Harness()
        let doc = try h.add(approve: false)
        h.engine.start(); defer { h.engine.stop() }
        h.store.send(ServiceRequest(.refresh, doc.id))
        h.store.send(ServiceRequest(.fetch, doc.id))
        try await Task.sleep(for: .milliseconds(400))
        #expect(await h.runs.commands.isEmpty)
        #expect(h.engine.nextRun(of: WidgetInstance(document: doc)) == nil)
    }

    /// WidgetForge issue #1: a refresh button on the desktop didn't re-run commands.
    @Test func desktopRefreshButtonRunsCommands() async throws {
        let h = Harness()
        let doc = try h.add()
        h.engine.start(); defer { h.engine.stop() }
        await h.until("the first run") { await h.runs.commands.count == 1 }
        // What the widget extension does on a click, from its own process.
        SpecStore(root: h.store.root).perform(NodeAction(type: .refresh), for: doc.id)
        await h.until("the click's run") { h.store.loadCommandResults(doc.id)?.values["c"] == .number(2) }
        #expect(h.store.takeRequests().isEmpty)
    }

    @Test func clickDuringARunIsNotLost() async throws {
        let h = Harness(delay: .milliseconds(300))
        let doc = try h.add()
        h.engine.start(); defer { h.engine.stop() }
        await h.until("the first run") { await h.runs.commands.count == 1 }
        h.store.send(ServiceRequest(.refresh, doc.id))
        await h.until("a second run") { await h.runs.commands.count == 2 }
    }

    @Test func requestsLeftWhileDownAreHandledAtStart() async throws {
        let h = Harness()
        let doc = try h.add()
        // Fresh result on disk, so nothing is due and only the request can cause a run.
        h.store.saveCommandResults(["c": .number(99)], for: doc.id)
        h.store.send(ServiceRequest(.refresh, doc.id))
        h.engine.start(); defer { h.engine.stop() }
        await h.until("the run") { h.store.loadCommandResults(doc.id)?.values["c"] == .number(1) }
    }

    @Test func restartDoesNotRerunFreshCommands() async throws {
        let h = Harness()
        let doc = try h.add()
        h.store.saveCommandResults(["c": .number(99)], for: doc.id)
        h.engine.start(); defer { h.engine.stop() }
        try await Task.sleep(for: .milliseconds(300))
        #expect(await h.runs.commands.isEmpty)
    }

    @Test func failureKeepsTheLastValue() async throws {
        let h = Harness()
        let doc = try h.add()
        h.engine.start(); defer { h.engine.stop() }
        await h.until("a value") { h.store.loadCommandResults(doc.id)?.values["c"] == .number(1) }
        let fetched = h.store.loadCommandResults(doc.id)?.fetchedAt
        await h.runs.setFails(true)
        h.store.send(ServiceRequest(.refresh, doc.id))
        await h.until("the failure") { h.store.loadCommandResults(doc.id)?.errors["c"] != nil }
        let after = h.store.loadCommandResults(doc.id)
        #expect(after?.values["c"] == .number(1))
        #expect(after?.fetchedAt == fetched)
    }

    @Test func liveWidgetsRepeatAndPauseWithTheDisplay() async throws {
        let h = Harness()
        _ = try h.add(live: 1)
        h.engine.start(); defer { h.engine.stop() }
        await h.until("three runs") { await h.runs.commands.count >= 3 }
        #expect(h.reloads.contains { if case .live = $0 { true } else { false } })
        h.paused = true
        try await Task.sleep(for: .milliseconds(1200))
        let count = await h.runs.commands.count
        try await Task.sleep(for: .milliseconds(1500))
        #expect(await h.runs.commands.count == count)
    }

    /// Web data that needs a key is the service's job, on the same schedule as commands.
    @Test func fetchesSourcesThatUseSecrets() {
        let h = Harness()
        let source = DataSource(id: "k", url: "https://api.example.com/?key={{secret:KEY}}&q={{param.city}}")
        let plain = DataSource(id: "p", url: "https://api.example.com/")
        let spec = WidgetSpec(name: "S", dataSources: [source, plain], layouts: [])
        let instance = WidgetInstance(document: WidgetDocument(prompts: [], spec: spec))
        #expect(instance.ownServiceSources.map(\.id) == ["k"])
        #expect(h.engine.nextRun(of: instance) == .distantPast)
        #expect(source.readsParameters && !plain.readsParameters)
        #expect(!SecretStore.unavailable.isAvailable)
    }

    @Test func picksUpWidgetsAddedWhileRunning() async throws {
        let h = Harness()
        h.engine.start(); defer { h.engine.stop() }
        let doc = try h.add()
        await h.until("a result") { h.store.loadCommandResults(doc.id) != nil }
    }

    @Test func servesMCPAndFollowsSettings() async throws {
        let h = Harness()
        h.engine.start(); defer { h.engine.stop() }
        #expect(h.store.loadServiceStatus()?.mcp == .off)
        let port = Int.random(in: 50000...60000)
        try h.store.saveSettings(ServiceSettings(mcpEnabled: true, mcpPort: port))
        await h.until("the server") { h.store.loadServiceStatus()?.mcp == .listening(port: port) }

        func post(host: String? = nil, _ body: String) async throws -> (Data, Int) {
            var r = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/mcp")!)
            r.httpMethod = "POST"
            r.httpBody = Data(body.utf8)
            if let host { r.setValue(host, forHTTPHeaderField: "Host") }
            let (data, response) = try await URLSession.shared.data(for: r)
            return (data, (response as! HTTPURLResponse).statusCode)
        }
        let (_, ok) = try await post(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"tester"}}}"#)
        #expect(ok == 200)
        await h.until("the client") { h.store.loadServiceStatus()?.clients["tester"] != nil }
        #expect(h.store.loadServiceStatus()?.isRunning == true)

        try h.store.saveSettings(ServiceSettings(mcpEnabled: false, mcpPort: port))
        await h.until("off") { h.store.loadServiceStatus()?.mcp == .off }
    }

    @Test func rejectsForeignHostsAndOrigins() async {
        let server = MCPHTTPServer(mcp: WidgetMCPServer(store: Harness().store))
        func status(_ headers: [String: String]) async -> Int {
            await server.route(HTTPRequest(method: "POST", path: "/mcp", headers: headers, body: Data(#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#.utf8))).status
        }
        #expect(await status(["host": "127.0.0.1:47631"]) == 200)
        #expect(await status(["host": "localhost:47631"]) == 200)
        #expect(await status(["host": "evil.example:47631"]) == 403)
        #expect(await status(["host": "127.0.0.1:47631", "origin": "https://evil.example"]) == 403)
    }
}

@Suite @MainActor struct AppearanceTests {
    private func render(_ appearance: WidgetAppearance, dark: Bool) -> Data? {
        let spec = WidgetSpec(name: "A", appearance: appearance, layouts: [
            Layout(family: .small, root: "t", nodes: [Node(id: "t", kind: .text, text: "Hello")]),
        ])
        return PNGRenderer.render(spec: spec, family: .small, context: .empty, colorScheme: dark ? .dark : .light)
    }

    @Test func locksToOneMode() throws {
        #expect(try #require(render(.auto, dark: false)) != render(.auto, dark: true))
        #expect(try #require(render(.light, dark: true)) == render(.light, dark: false))
        #expect(try #require(render(.light, dark: true)) == render(.auto, dark: false))
        #expect(try #require(render(.dark, dark: false)) == render(.auto, dark: true))
    }

    @Test func roundTripsAndStaysTerse() throws {
        let spec = WidgetSpec(name: "A", appearance: .light, layouts: [])
        let data = try JSONEncoder().encode(spec)
        #expect(try JSONDecoder().decode(WidgetSpec.self, from: data).appearance == .light)
        let auto = try JSONEncoder().encode(WidgetSpec(name: "A", layouts: []))
        #expect(!String(decoding: auto, as: UTF8.self).contains("appearance"))
    }
}

@Test func knowsAServiceWhoseAppWasReplaced() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("w1dget-moved-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder.appendingPathComponent("a"), withIntermediateDirectories: true)
    let tool = folder.appendingPathComponent("a/Sleeper"), process = Process()
    // Copies of the system's own tools may not run, so use one of ours.
    let cli = Bundle(for: BundleMarker.self).bundleURL.deletingLastPathComponent().appendingPathComponent("w1dget")
    try FileManager.default.copyItem(at: cli, to: tool)
    process.executableURL = tool
    process.arguments = ["mcp", "--local", "--store", folder.path]
    process.standardInput = Pipe()
    try process.run()
    defer { process.terminate() }
    usleep(200_000)
    let status = ServiceStatus(pid: process.processIdentifier, version: "1")
    #expect(status.isRunning && !status.isLeftBehind)
    try FileManager.default.moveItem(at: folder.appendingPathComponent("a"), to: folder.appendingPathComponent("b"))
    #expect(!status.isRunning && status.isLeftBehind)
    process.terminate()
    process.waitUntilExit()
    #expect(!status.isRunning && !status.isLeftBehind)
}
private final class BundleMarker {}

@Suite struct DrawingTests {
    /// The CLI next to the test bundle, which the app ships as its helper.
    private static let cli: URL? = {
        final class Here {}
        let url = Bundle(for: Here.self).bundleURL.deletingLastPathComponent().appendingPathComponent("w1dget")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }()

    private let request = Drawing.Request(
        spec: WidgetSpec(name: "D", layouts: [Layout(family: .small, root: "t", nodes: [Node(id: "t", kind: .text, text: "Hello")])]),
        context: .empty, families: [.small]
    )

    @Test func helperDrawsTheSamePictures() async throws {
        // SwiftPM marks its executables as built for the oldest macOS we support, and macOS
        // gives those older system colors. The app ships an Xcode build, so mark a copy alike.
        let cli = try #require(Self.cli)
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("w1dget-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: copy) }
        try shell("vtool -set-build-version macos 14.0 $(xcrun --sdk macosx --show-sdk-version) -replace -output '\(copy.path)' '\(cli.path)' && codesign -fs - '\(copy.path)'")
        let helper = try await Drawing.helper(copy).draw(request)
        let local = try await Drawing.inProcess.draw(request)
        let ours = try pixels(helper.images["small"]), theirs = try pixels(local.images["small"])
        let worst = zip(ours, theirs).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) }
        // Text edges may round differently by one step; wrong system colors are off by far more.
        #expect(ours.count == theirs.count && worst <= 1, "off by up to \(worst) of 255")
        #expect(helper.overflows == local.overflows)
    }

    @Test func helperAnswersEveryPictureOrder() async throws {
        let cli = try #require(Self.cli)
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent("w1dget-ran-\(UUID().uuidString)")
        var withCommand = request.spec
        withCommand.dataSources = [DataSource(id: "c", command: "touch '\(marker.path)'")]
        var ticking = request.spec
        ticking.layouts = [Layout(family: .small, root: "t", nodes: [Node(id: "t", kind: .date, text: "2030-01-01T00:00:00Z", dateStyle: .relative)])]
        var orders = [request.spec, withCommand, ticking].map {
            PictureOrder(spec: $0, context: .empty, family: .small, dark: true, scale: 1, fetches: true)
        }
        orders.append(orders[0])
        orders[3].onlyOutput = true
        var answers: [Int: WidgetPicture] = [:]
        for await picture in WidgetPicture.order(orders, from: cli) { answers[picture.index] = picture }
        #expect(answers.keys.sorted() == [0, 1, 2, 3])
        #expect(answers[0]?.png != nil && answers[0]?.output == nil)
        #expect(answers[1]?.png != nil)
        #expect(!FileManager.default.fileExists(atPath: marker.path), "drawing a picture ran a command")
        #expect(answers[2]?.output != nil, "a running timer needs the live view")
        #expect(answers[3]?.png == nil && answers[3]?.output != nil)
    }

    @Test func readsRequestsOfTheVersionBefore() throws {
        var old = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        #expect(old.removeValue(forKey: "both") != nil)
        let read = try JSONDecoder().decode(Drawing.Request.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(!read.both && read.families == request.families)
    }

    @Test func brokenHelperGivesNoPictures() async {
        let order = PictureOrder(spec: request.spec, context: .empty, family: .small, dark: false, scale: 1)
        for helper in ["/usr/bin/false", "/nowhere/w1dget-mcp"] {
            for await _ in WidgetPicture.order([order], from: URL(fileURLWithPath: helper)) { Issue.record("\(helper) drew something") }
        }
    }

    /// The decoded picture: two PNG files of the same picture needn't have the same bytes.
    private func pixels(_ png: Data?) throws -> [UInt8] {
        let image = try #require(png.flatMap(NSBitmapImageRep.init(data:))?.cgImage)
        var out = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(
            data: &out, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return out
    }

    private func shell(_ command: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
    }

    @Test func brokenHelpersReportInsteadOfHanging() async {
        // Exits at once without reading its input; then one that never answers.
        await #expect(throws: Drawing.Failure.self) { try await Drawing.helper(URL(fileURLWithPath: "/usr/bin/false")).draw(request) }
        await #expect(throws: Drawing.Failure.self) { try await Drawing.helper(URL(fileURLWithPath: "/usr/bin/yes"), timeout: 0.3).draw(request) }
    }
}

@Suite struct AgentRunTests {
    private let id = UUID(uuidString: "D1C6640E-C2E1-40C2-8775-5E9C3F475CA0")!

    @Test func readsClaudeOutput() {
        #expect(AgentEvent.parse(#"{"type":"assistant","message":{"content":[{"type":"text","text":"On it"},{"type":"tool_use","name":"mcp__w1dget__create_widget","input":{}}]}}"#)
            == [.message("On it"), .tool("create_widget")])
        #expect(AgentEvent.parse(#"{"type":"user","message":{"content":[{"type":"tool_result","content":[{"type":"text","text":"Created widget \"Moon (id: x)\" (id: D1C6640E-C2E1-40C2-8775-5E9C3F475CA0). Sizes: small."}]}]}}"#)
            == [.saved])
        #expect(AgentEvent.parse(#"{"type":"result","is_error":true,"result":"Not logged in"}"#) == [.failed("Not logged in")])
        #expect(AgentEvent.parse(#"{"type":"result","is_error":false,"result":"Done"}"#) == [.message("Done")])
    }

    @Test func readsCodexOutput() {
        #expect(AgentEvent.parse(#"{"type":"item.started","item":{"type":"mcp_tool_call","server":"w1dget","tool":"preview_widget","result":null}}"#) == [.tool("preview_widget")])
        #expect(AgentEvent.parse(#"{"type":"item.completed","item":{"type":"mcp_tool_call","tool":"update_widget","result":{"content":[{"type":"text","text":"Updated widget \"Moon\" (id: D1C6640E-C2E1-40C2-8775-5E9C3F475CA0). Sizes: small."}]}}}"#) == [.saved])
        #expect(AgentEvent.parse(#"{"type":"turn.failed","error":{"message":"usage limit"}}"#) == [.failed("usage limit")])
    }

    /// A widget's own text can end up in tool replies; only a save counts as one.
    @Test func ignoresOtherOutput() {
        #expect(AgentEvent.parse("Reading additional input from stdin...").isEmpty)
        #expect(AgentEvent.parse(#"{"type":"user","message":{"content":[{"type":"tool_result","content":[{"type":"text","text":"Sample (id: D1C6640E-C2E1-40C2-8775-5E9C3F475CA0)"}]}]}}"#).isEmpty)
    }

    @Test func saysWhatItCouldNotReach() {
        #expect(AgentEvent.needs(in: "CAN'T REACH: d4sh, \"l3dger\"") == ["d4sh", "l3dger"])
        #expect(AgentEvent.needs(in: "Nothing was saved.\n**CAN\u{2019}T REACH:** my bank.") == ["my bank"])
        #expect(AgentEvent.needs(in: "CAN'T REACH:") == [])
        #expect(AgentEvent.needs(in: "Shows places you can't reach: Mars and Venus.") == nil)
        #expect(LocalAgent.prompt(request: "x", changing: nil).contains("CAN'T REACH: name, name"))
    }

    /// The request goes through a shell, so nothing in it may run.
    @Test func handsARequestToTerminalUnchanged() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let request = "it's $(touch ran) `touch ran` \"q\" \\ '; touch ran; '\nsecond line"
        let prompt = LocalAgent.handover(request: request, changing: nil, needs: ["d4sh"])
        #expect(prompt.contains(request) && prompt.contains("d4sh"))
        let script = folder.appendingPathComponent("it's.command")
        try LocalAgent.terminalScript(tool: URL(fileURLWithPath: "/bin/echo"), prompt: prompt).write(to: script, atomically: true, encoding: .utf8)
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-f", script.path]
        process.environment = ["HOME": folder.path, "TERM": "dumb", "PATH": "/usr/bin:/bin"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        #expect(text.hasSuffix(prompt + "\n"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test func givesAgentsOnlyWidgetTools() throws {
        let claude = LocalAgent.claude.arguments(endpoint: "http://127.0.0.1:1/mcp")
        #expect(claude[try #require(claude.firstIndex(of: "--tools")) + 1] == "")
        #expect(claude.contains("--strict-mcp-config") && !claude.joined().contains("delete"))
        let codex = LocalAgent.codex.arguments(endpoint: "http://127.0.0.1:1/mcp")
        #expect(codex.contains("shell_tool") && codex.contains("read-only") && !codex.joined().contains("delete"))
    }

    @Test func locatesAgentsOutsideThePath() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let bin = home.appendingPathComponent(".local/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let tool = bin.appendingPathComponent("claude")
        FileManager.default.createFile(atPath: tool.path, contents: Data(), attributes: [.posixPermissions: 0o755])
        #expect(LocalAgent.claude.locate(path: "/nonexistent", home: home.path)?.path == tool.path)
    }
}


@Suite struct PurposeTests {
    @Test func survivesSaving() throws {
        let source = DataSource(id: "disk", command: "df", purpose: "Free space on your Mac")
        #expect(try JSONDecoder().decode(DataSource.self, from: JSONEncoder().encode(source)) == source)
    }
}
