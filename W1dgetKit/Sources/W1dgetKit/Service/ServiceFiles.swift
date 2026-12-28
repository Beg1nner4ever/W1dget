import Darwin
import Foundation

/// The widget kinds the extension registers.
public enum WidgetKinds {
    public static let regular = "W1dgetWidget"
    /// Widgets with `liveSeconds`, reloaded on their own so the others don't redraw with them.
    public static let live = "W1dgetLiveWidget"
}

/// Settings the app writes and the background service reads.
public struct ServiceSettings: Codable, Hashable, Sendable {
    public var mcpEnabled: Bool
    public var mcpPort: Int

    public init(mcpEnabled: Bool = true, mcpPort: Int = Int(MCPHTTPServer.defaultPort)) {
        self.mcpEnabled = mcpEnabled
        self.mcpPort = mcpPort
    }
}

/// What the background service reports about itself.
public struct ServiceStatus: Codable, Hashable, Sendable {
    public enum MCP: Codable, Hashable, Sendable {
        case off
        case listening(port: Int)
        case failed(String)
    }

    public var pid: Int32
    /// The running executable's path, as the kernel reports it.
    public var path: String?
    public var version: String
    /// Modification date of the executable the service was launched from.
    public var executableModified: Date?
    public var startedAt: Date
    public var mcp: MCP
    /// AI clients that connected, by the name they gave, with the last time each did.
    public var clients: [String: Date]

    public init(pid: Int32 = getpid(), version: String, executableModified: Date? = BuildStamp.launched,
                startedAt: Date = Date(), mcp: MCP = .off, clients: [String: Date] = [:]) {
        self.pid = pid
        path = Self.executablePath(of: pid)
        self.version = version
        self.executableModified = executableModified
        self.startedAt = startedAt
        self.mcp = mcp
        self.clients = clients
    }

    /// Whether the process that wrote this still runs. Compares the executable
    /// too, because macOS reuses process ids.
    public var isRunning: Bool {
        guard let path else { return false }
        return Self.executablePath(of: pid) == path
    }

    /// Whether it still runs from an app that has since been replaced: an update moves the old one
    /// aside, so its path is no longer the one it wrote down. Only a restart brings the new version.
    public var isLeftBehind: Bool {
        guard let path, !isRunning else { return false }
        var name = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &name, UInt32(name.count)) > 0 else { return false }
        return String(cString: name) == URL(fileURLWithPath: path).lastPathComponent
    }

    private static func executablePath(of pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }
}

/// Something the app or a desktop widget asks the service to do.
public struct ServiceRequest: Hashable, Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        /// Fetch what only the service can (a refresh button on the desktop; the widget
        /// extension refetches the rest itself).
        case refresh
        /// Fetch everything the widget reads.
        case fetch
    }

    public var kind: Kind
    /// A widget's or a variant's id.
    public var id: UUID

    public init(_ kind: Kind, _ id: UUID) {
        self.kind = kind
        self.id = id
    }
}

// The app, the service and the sandboxed widget extension share one folder, so they talk through
// files in it: it is the only channel the extension has, and nothing is lost while a side is down.
public extension SpecStore {
    var specsDirectory: URL { root.appendingPathComponent("specs", isDirectory: true) }
    var cacheDirectory: URL { root.appendingPathComponent("cache", isDirectory: true) }
    var requestsDirectory: URL { root.appendingPathComponent("requests", isDirectory: true) }

    /// Creates the folders the app and the service watch.
    func prepareDirectories() {
        for dir in [specsDirectory, cacheDirectory, requestsDirectory] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    // MARK: Requests

    func send(_ request: ServiceRequest) {
        try? FileManager.default.createDirectory(at: requestsDirectory, withIntermediateDirectories: true)
        try? Data().write(to: requestsDirectory.appendingPathComponent("\(request.id.uuidString).\(request.kind.rawValue)"))
    }

    /// Takes every waiting request; each is returned once.
    func takeRequests() -> [ServiceRequest] {
        let files = (try? FileManager.default.contentsOfDirectory(at: requestsDirectory, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { url in
            guard let kind = ServiceRequest.Kind(rawValue: url.pathExtension),
                  let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { return nil }
            try? FileManager.default.removeItem(at: url)
            return ServiceRequest(kind, id)
        }
    }

    // MARK: Settings and status

    private var settingsURL: URL { root.appendingPathComponent("settings.json") }
    private var statusURL: URL { root.appendingPathComponent("service-status.json") }

    func loadSettings() -> ServiceSettings {
        (try? JSONDecoder().decode(ServiceSettings.self, from: Data(contentsOf: settingsURL))) ?? ServiceSettings()
    }

    func saveSettings(_ settings: ServiceSettings) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(settings).write(to: settingsURL, options: .atomic)
    }

    func loadServiceStatus() -> ServiceStatus? {
        try? JSONDecoder().decode(ServiceStatus.self, from: Data(contentsOf: statusURL))
    }

    func saveServiceStatus(_ status: ServiceStatus) {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? JSONEncoder().encode(status).write(to: statusURL, options: .atomic)
    }
}

/// Calls back when files are added to, replaced in or removed from a folder.
public final class DirectoryWatcher: @unchecked Sendable {
    private let source: DispatchSourceFileSystemObject

    /// `onChange` runs on the main queue, at most once per `coalesce` interval.
    public init?(_ directory: URL, coalesce: TimeInterval = 0.05, onChange: @escaping @MainActor () -> Void) {
        let fd = open(directory.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        var scheduled = false
        source.setEventHandler {
            guard !scheduled else { return }
            scheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + coalesce) {
                scheduled = false
                MainActor.assumeIsolated { onChange() }
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
    }

    deinit { source.cancel() }
}

/// Starts and restarts the background service through launchd.
public enum ServiceControl {
    public static let label = "com.beg1nner.w1dget.service"
    /// The launchd plist inside the app bundle, as `SMAppService.agent(plistName:)` wants it.
    public static let plistName = "w1dget.service.plist"
    /// The argument that makes the app's executable run as the service.
    public static let argument = "--service"

    /// Asks launchd to run the service; `restart` replaces a running one. False when the
    /// service isn't registered (W1dget was never opened, or was turned off).
    @discardableResult
    public static func start(restart: Bool = false) -> Bool {
        launchctl(["kickstart"] + (restart ? ["-k"] : [])) == 0
    }

    /// Whether launchd has never heard of the service. Any other trouble isn't cured by registering it again.
    public static func isUnknown() -> Bool { launchctl(["print"]) == 113 }

    private static func launchctl(_ arguments: [String]) -> Int32? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = arguments + ["gui/\(getuid())/\(label)"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        p.waitUntilExit()
        return p.terminationStatus
    }
}
