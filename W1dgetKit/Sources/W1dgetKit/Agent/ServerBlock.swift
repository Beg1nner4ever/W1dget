import Foundation

/// W1dget's entry in a settings file that isn't JSON. These files are never written by a
/// serializer, which would drop comments: only the lines of our own entry change.
protocol ServerBlock {
    var address: String? { get }
    var enabled: Bool { get }
    /// The app's own limits keep it from making widgets.
    var isLimited: Bool { get }
    /// The file with our entry at `endpoint`, or without it. `existing` is nil for a new file.
    func updating(_ endpoint: String?, existing: Data?, check: SettingsCheck) throws -> Data
}

/// An address of W1dget's. One limited to a single job or widget must keep its limits, so it doesn't count.
func isLocal(_ address: String) -> Bool {
    guard let url = URLComponents(string: address), let host = url.host else { return false }
    return ["127.0.0.1", "localhost", "[::1]"].contains(host) && url.scheme == "http" && url.path == "/mcp"
        && url.query == nil && url.fragment == nil && url.user == nil && url.password == nil
}

/// Goose's extension in its YAML settings. Finds the lines by their layout; `SettingsCheck` then has a real
/// parser confirm that nothing but our entry changed.
struct YAMLBlock: ServerBlock {
    private let lines: [String]
    private let newline: String
    private var start: Int?
    private var fields: [Int] = []
    private var extensions: Int?
    private var indent = "  "
    private(set) var address: String?
    private(set) var enabled = true
    let isLimited = false
    private var urlLine: Int?
    private var enabledLine: Int?

    init(_ data: Data) throws {
        guard let text = String(data: data, encoding: .utf8) else { throw SetupError.invalid }
        // One kind of line ending only, or a comment would seem to reach past its own line.
        let bytes = Array(data), feeds = bytes.filter { $0 == 10 }.count, returns = bytes.filter { $0 == 13 }.count
        let pairs = zip(bytes, bytes.dropFirst()).filter { $0 == 13 && $1 == 10 }.count
        guard returns == pairs, pairs == 0 || pairs == feeds,
              !text.unicodeScalars.contains(where: { ["\u{85}", "\u{2028}", "\u{2029}"].contains($0) }) else { throw SetupError.invalid }
        newline = pairs > 0 ? "\r\n" : "\n"
        lines = text.components(separatedBy: newline)
        var inside = false, inExtensions = false
        var childIndent: Int?
        for (i, line) in lines.enumerated() {
            // A # starts a comment only after a space.
            let raw = line.replacingOccurrences(of: #"(^|\s)#.*$"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            if raw.isEmpty { continue }
            let spaces = line.prefix { $0 == " " }.count
            if spaces == 0 {
                inside = false
                inExtensions = raw == "extensions:" || raw == "extensions: {}"
                if inExtensions {
                    guard extensions == nil else { throw SetupError.invalid }
                    extensions = i
                } else if raw.hasPrefix("extensions:") || raw.hasPrefix("\"extensions\"") || raw.hasPrefix("'extensions'") {
                    throw SetupError.invalid
                }
                continue
            }
            guard inExtensions else { continue }
            if childIndent == nil { childIndent = spaces; indent = String(repeating: " ", count: spaces) }
            if spaces == childIndent {
                inside = raw == "w1dget:"
                if inside {
                    guard start == nil else { throw SetupError.invalid }
                    start = i
                } else if raw.hasPrefix("w1dget:") || raw.hasPrefix("\"w1dget\"") || raw.hasPrefix("'w1dget'") { throw SetupError.conflict }
                continue
            }
            guard inside else { continue }
            fields.append(i)
            let parts = raw.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            let value = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            switch parts[0] {
            case "uri":
                guard address == nil, isLocal(value) else { throw SetupError.conflict }
                address = value
                urlLine = i
            case "enabled":
                guard enabledLine == nil, ["true", "false"].contains(value) else { throw SetupError.invalid }
                enabled = value == "true"
                enabledLine = i
            case "name" where value != "w1dget", "type" where value != "streamable_http": throw SetupError.conflict
            default: break
            }
        }
        if start != nil && address == nil { throw SetupError.conflict }
    }

    func updating(_ endpoint: String?, existing: Data?, check: SettingsCheck) throws -> Data {
        var result = lines
        if let endpoint, let urlLine, let address {
            func replace(_ index: Int, _ old: String, _ new: String) throws {
                guard let range = result[index].range(of: old) else { throw SetupError.invalid }
                result[index].replaceSubrange(range, with: new)
            }
            try replace(urlLine, address, endpoint)
            if !enabled, let enabledLine { try replace(enabledLine, "false", "true") }
        } else if let endpoint {
            if extensions == nil {
                if result.last == "" { result.removeLast() }
                result += ["extensions:", ""]
            }
            let index = extensions ?? (result.count - 2)
            result[index] = result[index].replacingOccurrences(of: "extensions: {}", with: "extensions:")
            let entry = ["w1dget:", "  type: streamable_http", "  name: w1dget", "  enabled: true", "  uri: \"\(endpoint)\""]
            result.insert(contentsOf: entry.map { indent + $0 }, at: index + 1)
        } else if let start {
            for i in ([start] + fields).sorted(by: >) { result.remove(at: i) }
            if let index = extensions {
                let next = result.dropFirst(index + 1).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
                if next?.first != " " { result[index] = result[index].replacingOccurrences(of: "extensions:", with: "extensions: {}") }
            }
        }
        let updated = Data(result.joined(separator: newline).utf8)
        try check.yaml(from: existing ?? Data(), to: updated, was: address, becomes: endpoint)
        return updated
    }
}

/// Has a real parser look at settings, in a private folder: no project settings, no sign-ins.
struct SettingsCheck {
    let cli: URL?, app: String, path: String?

    /// The app's own parser, which only reads.
    func toml(_ data: Data) throws {
        guard let cli else { throw SetupError.validation }
        try inPrivate { folder in
            let dir = folder.appendingPathComponent("." + app)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
            try SettingsFile.save(data, to: dir.appendingPathComponent("config.toml"), replacing: nil)
            // Grok exits successfully even on malformed settings, but says so. Codex warns about other things there.
            return try run(cli, ["mcp", "list", "--json"], in: folder, mustBeSilent: app == "grok")
        }
    }

    /// Both versions, compared by the parser that comes with macOS: apart from our entry they must say the same.
    func yaml(from old: Data, to new: Data, was: String?, becomes: String?) throws {
        let ruby = URL(fileURLWithPath: "/usr/bin/ruby")
        guard FileManager.default.isExecutableFile(atPath: ruby.path) else { throw SetupError.validation }
        try inPrivate { folder in
            for (name, data) in [("old", old), ("new", new)] { try SettingsFile.save(data, to: folder.appendingPathComponent(name), replacing: nil) }
            return try run(ruby, ["--disable=gems", "-rpsych", "-rdate", "-e", Self.script, was ?? "", becomes ?? ""], in: folder, mustBeSilent: false)
        }
    }

    private static let script = """
    def check(node)
      return unless node
      # Taking our entry out could leave a reference without its target.
      exit 1 if node.alias? || (node.respond_to?(:anchor) && node.anchor)
      if node.mapping?
        keys = node.children.each_slice(2).map { |key, _| key.scalar? ? key.value : exit(1) }
        exit 1 if keys.uniq.length != keys.length
      end
      node.children&.each { |child| check(child) }
    end
    def load(name)
      text = File.read(name, encoding: "UTF-8")
      docs = Psych.parse_stream(text).children
      exit 1 if docs.length > 1
      root = docs.first&.root
      exit 1 if root && !root.mapping? && !(root.scalar? && root.value == "")
      check(root)
      all = Psych.safe_load(text, permitted_classes: [Date, Time, Symbol]) || {}
      list = all.delete("extensions") || {}
      exit 1 unless list.is_a?(Hash)
      ours = list.delete("w1dget")
      exit 1 unless ours.nil? || ours.is_a?(Hash)
      uri = ours&.delete("uri")
      ours&.delete("enabled")
      [all, list, uri, ours]
    end
    a, b = load("old"), load("new")
    exit 1 unless a[0] == b[0] && a[1] == b[1] && a[2].to_s == ARGV[0] && b[2].to_s == ARGV[1]
    exit 1 if a[3] && b[3] && a[3] != b[3]
    """

    private func inPrivate(_ body: (URL) throws -> Bool) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("w1dget-config-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        guard try body(folder) else { throw SetupError.invalid }
    }

    private func run(_ tool: URL, _ arguments: [String], in folder: URL, mustBeSilent: Bool) throws -> Bool {
        let process = Process(), errors = Pipe()
        process.executableURL = tool
        process.arguments = arguments
        process.environment = ["HOME": folder.path, "CFFIXED_USER_HOME": folder.path, "PATH": path ?? "/usr/bin:/bin", "CI": "1", "NO_COLOR": "1"]
        process.currentDirectoryURL = folder
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        try process.run()
        let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: deadline)
        defer { deadline.cancel() }
        var said = false
        while !errors.fileHandleForReading.availableData.isEmpty { said = true }
        process.waitUntilExit()
        return process.terminationStatus == 0 && !(mustBeSilent && said)
    }
}
