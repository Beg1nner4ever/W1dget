import AppKit
import Foundation
import Observation
import os
import W1dgetKit

private let log = Logger(subsystem: "W1dget", category: "maker")

/// Makes and changes widgets from a sentence, by running the Claude Code or Codex that is already
/// on this Mac. See `LocalAgent` for what such a run can and can't reach.
@MainActor
@Observable
final class WidgetMaker {
    struct Job: Identifiable {
        enum State: Equatable { case working, stopping, stopped, done, failed(String)
            /// It needs something only the user's own agent can get at: the names, as the user wrote them.
            case needsAccess([String])
        }

        let id = UUID()
        let agent: LocalAgent
        let request: String
        /// The widget being changed, or the one that was made once it exists.
        var widget: UUID?
        let isChange: Bool
        /// It saved something: a run can also end with only an explanation.
        var hasSaved = false
        /// What came of putting things back, after a run that didn't end well.
        var undo: JobUndo?
        let startedAt = Date()
        var stage = Stage.thinking { didSet { furthest = max(furthest, stage.rawValue) } }
        /// Agents go back to drawing after a look; the bar only moves forward.
        private(set) var furthest = 0
        var state = State.working
        /// From an earlier launch, kept because it didn't work out.
        var isKept = false
        /// The agent's closing words.
        var reply = ""
        /// What it printed last, for developer mode.
        var details = ""
    }

    /// Where a run is, in the order runs usually go.
    enum Stage: Int, CaseIterable {
        case thinking, reading, drawing, checking

        init?(tool: String) {
            switch tool {
            case "get_design_guide", "list_widgets", "get_widget": self = .thinking
            case "sample_data_source", "list_secrets": self = .reading
            case "create_widget", "update_widget", "save_variant": self = .drawing
            case "preview_widget": self = .checking
            default: return nil
            }
        }

        var title: String {
            switch self {
            case .thinking: "Thinking it through"
            case .reading: "Finding the data"
            case .drawing: "Drawing your widget"
            case .checking: "Checking how it looks"
            }
        }
    }

    private(set) var jobs: [Job] = []
    /// Agents found on this Mac; nil until looked for.
    private(set) var installed: [LocalAgent: URL]?
    var preferred: LocalAgent {
        didSet { UserDefaults.standard.set(preferred.rawValue, forKey: "preferredAgent") }
    }
    /// Called when a job has ended, however it ended. Says what came of putting things back, if it tried.
    @ObservationIgnored var onEnd: (Job) -> JobUndo? = { _ in nil }
    @ObservationIgnored private let store: SpecStore
    @ObservationIgnored private var runs: [UUID: Run] = [:]

    /// The process of a job. It exists before it's launched, and must not be told to end until then.
    private final class Run {
        let process = Process()
        private(set) var isStopped = false

        func stop() {
            isStopped = true
            guard process.isRunning else { return }
            process.terminate()
            let process = process
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
        }
    }

    init(store: SpecStore) {
        self.store = store
        store.forgetAllJobs()
        jobs = KeptRequest.load().map(\.job)
        preferred = UserDefaults.standard.string(forKey: "preferredAgent").flatMap(LocalAgent.init) ?? .claude
    }

    var agents: [LocalAgent] { LocalAgent.allCases.filter { installed?[$0] != nil } }
    var agent: LocalAgent? { agents.contains(preferred) ? preferred : agents.first }
    var isWorking: Bool { !runs.isEmpty }

    func job(for widget: UUID) -> Job? { jobs.last { $0.isChange && $0.widget == widget } }

    /// `askingShell` also runs the user's shell for its PATH: only when they asked for something, never at launch.
    func locateAgents(askingShell: Bool = false) async {
        // One the shell once told about stays, as long as it is there.
        let known = installed ?? [:]
        installed = await Task.detached {
            Dictionary(uniqueKeysWithValues: LocalAgent.allCases.compactMap { agent in
                (agent.locate() ?? known[agent].flatMap { FileManager.default.isExecutableFile(atPath: $0.path) ? $0 : nil } ?? (askingShell ? agent.locate(path: CommandRunner.userPath) : nil)).map { (agent, $0) }
            })
        }.value
    }

    func make(_ request: String, changing widget: WidgetDocument? = nil, endpoint: String) {
        let request = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty, let agent, let tool = installed?[agent] else { return }
        if let widget { jobs.filter { $0.isChange && $0.widget == widget.id }.forEach { dismiss($0.id) } }
        var job = Job(agent: agent, request: request, widget: widget?.id, isChange: widget != nil)
        do { try store.beginJob(job.id, changing: widget?.id) } catch { job.state = .failed("W1dget couldn't get started. \(error.localizedDescription)") }
        jobs.append(job)
        guard job.state == .working else { return }
        run(job, tool: tool, endpoint: ToolScope(job: job.id, widget: widget?.id).address(endpoint))
    }

    /// Ends a run. The job stays, so that nothing the user typed is lost.
    func stop(_ id: UUID) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), let run = runs[id] else { return }
        jobs[index].state = .stopping
        // First the service: from here nothing is saved, however long the agent takes to end.
        store.endJob(id)
        run.stop()
    }

    func dismiss(_ id: UUID) {
        guard runs[id] == nil else { return }
        jobs.removeAll { $0.id == id }
        store.forgetJob(id)
        KeptRequest.save(jobs)
    }

    /// Before the app quits: ends every run and says which ones they were.
    func stopAll() -> [Job] {
        let unfinished = jobs.filter { runs[$0.id] != nil }
        unfinished.forEach { store.endJob($0.id) }
        runs.values.forEach { $0.stop() }
        let deadline = Date().addingTimeInterval(0.3)
        while runs.values.contains(where: \.process.isRunning), Date() < deadline { usleep(20_000) }
        for run in runs.values where run.process.isRunning { kill(run.process.processIdentifier, SIGKILL) }
        return unfinished
    }

    private func run(_ job: Job, tool: URL, endpoint: String) {
        let run = Run()
        let process = run.process
        process.executableURL = tool
        process.arguments = job.agent.arguments(endpoint: endpoint)
        // An empty folder of its own: nothing of the user's to read, and no project rules to follow.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("w1dget-maker", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        process.currentDirectoryURL = folder
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output

        let id = job.id
        let prompt = Data(LocalAgent.prompt(request: job.request, changing: job.widget).utf8)
        runs[id] = run
        Task {
            let environment = await Task.detached { () -> [String: String] in
                var env = ProcessInfo.processInfo.environment
                if let path = CommandRunner.userPath { env["PATH"] = path }
                // Set when W1dget itself was opened from an agent, which then refuses to nest.
                for key in ["CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT"] { env[key] = nil }
                return env
            }.value
            // Stopped before it began.
            guard !run.isStopped else { return finish(id, failure: nil) }
            process.environment = environment
            do { try process.run() } catch {
                finish(id, failure: "\(job.agent.name) couldn't start. \(error.localizedDescription)")
                return
            }
            let timeout = Task { try await Task.sleep(for: .seconds(900)); run.stop() }
            Task.detached {
                // The agent may exit without reading; that must not take the app down with it.
                _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                try? input.fileHandleForWriting.write(contentsOf: prompt)
                try? input.fileHandleForWriting.close()
            }
            do {
                for try await line in output.fileHandleForReading.bytes.lines { received(line, id) }
            } catch { log.error("reading the agent failed: \(error.localizedDescription, privacy: .public)") }
            await Task.detached { process.waitUntilExit() }.value
            timeout.cancel()
            finish(id, failure: process.terminationStatus == 0 ? nil : "")
        }
    }

    private func received(_ line: String, _ id: UUID) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[index].details = String((jobs[index].details + line.prefix(2000) + "\n").suffix(20_000))
        for event in AgentEvent.parse(line) {
            switch event {
            case .tool(let name): if let stage = Stage(tool: name) { jobs[index].stage = stage }
            case .saved: note(store.job(id), at: index)
            case .message(let text): jobs[index].reply = text
            case .failed(let why): if jobs[index].state == .working { jobs[index].state = .failed(Self.explain(why, jobs[index].agent)) }
            }
        }
    }

    private func note(_ record: JobRecord?, at index: Int) {
        guard let record else { return }
        jobs[index].widget = record.widget
        jobs[index].hasSaved = record.hasSaved
    }

    private func finish(_ id: UUID, failure: String?) {
        runs[id] = nil
        let record = store.endJob(id)
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        note(record, at: index)
        let job = jobs[index]
        switch job.state {
        case .stopping: jobs[index].state = .stopped
        case .working:
            if let failure {
                jobs[index].state = .failed(failure.isEmpty ? "\(job.agent.name) stopped before it was finished." : failure)
            } else if let needs = AgentEvent.needs(in: job.reply) {
                jobs[index].state = .needsAccess(needs)
            } else if !job.hasSaved {
                jobs[index].state = .failed(job.reply.isEmpty ? "\(job.agent.name) finished without changing anything." : job.reply)
            } else {
                jobs[index].state = .done
            }
        case .stopped, .done, .failed, .needsAccess: break
        }
        let undo = onEnd(jobs[index])
        if let index = jobs.firstIndex(where: { $0.id == id }) { jobs[index].undo = undo }
        // Never what was asked or answered: those can be private.
        let ending = switch jobs.first(where: { $0.id == id })?.state {
        case .done?: "done"
        case .stopped?: "stopped"
        case .needsAccess?: "needs access"
        default: "failed"
        }
        log.notice("a request ended: \(ending, privacy: .public)")
        KeptRequest.save(jobs)
    }

    /// Opens the user's own agent in Terminal with the request. It has their connections there, and
    /// it asks them whatever it normally asks.
    func continueInTerminal(_ job: Job) throws {
        guard let tool = installed?[job.agent] else { throw CocoaError(.fileNoSuchFile) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("w1dget-\(job.id.uuidString).command")
        let script = LocalAgent.terminalScript(tool: tool, prompt: job.handover)
        guard FileManager.default.createFile(atPath: file.path, contents: Data(script.utf8), attributes: [.posixPermissions: 0o700]),
              NSWorkspace.shared.open(file) else { throw CocoaError(.fileWriteUnknown) }
    }

    /// The few failures people can fix themselves, in words that say how.
    static func explain(_ why: String, _ agent: LocalAgent) -> String {
        let text = why.lowercased()
        if text.contains("log in") || text.contains("login") || text.contains("logged in") || text.contains("api key") || text.contains("unauthorized") || text.contains("401") {
            return "\(agent.name) isn't signed in. Open it once, sign in, then try again."
        }
        if text.contains("limit") || text.contains("quota") || text.contains("credit") {
            return "Your \(agent.name) plan has reached its limit for now. Try again later, or use another agent."
        }
        return "\(agent.name) ran into a problem. Try again in a moment."
    }
}

extension WidgetMaker.Job {
    /// The request in words any connected agent understands.
    var handover: String {
        let needs = if case .needsAccess(let names) = state { names } else { [String]() }
        return LocalAgent.handover(request: request, changing: isChange ? widget : nil, needs: needs)
    }
}

/// A request that didn't work out and the reason, kept until the user dismisses it.
private struct KeptRequest: Codable {
    let agent: LocalAgent, request: String, widget: UUID?, isChange: Bool
    let reason: String?, needs: [String]?
    private static let key = "unfinishedRequests"

    var job: WidgetMaker.Job {
        var job = WidgetMaker.Job(agent: agent, request: request, widget: widget, isChange: isChange)
        job.state = needs.map { .needsAccess($0) } ?? .failed(reason ?? "")
        job.isKept = true
        return job
    }

    static func load() -> [KeptRequest] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([KeptRequest].self, from: $0) } ?? []
    }

    static func save(_ jobs: [WidgetMaker.Job]) {
        let kept = jobs.compactMap { job -> KeptRequest? in
            let widget = job.isChange ? job.widget : nil
            return switch job.state {
            case .failed(let why): KeptRequest(agent: job.agent, request: job.request, widget: widget, isChange: job.isChange, reason: why, needs: nil)
            case .needsAccess(let names): KeptRequest(agent: job.agent, request: job.request, widget: widget, isChange: job.isChange, reason: nil, needs: names)
            default: nil
            }
        }
        UserDefaults.standard.set(try? JSONEncoder().encode(Array(kept.suffix(5))), forKey: key)
    }
}
