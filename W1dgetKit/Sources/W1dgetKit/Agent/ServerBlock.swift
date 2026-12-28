import Foundation

/// Recognize the documented table/block syntax only. Never round-trip another
/// service's settings through a serializer (Grok's writer drops comments).
struct ServerBlock {
    private let lines: [String]
    private let yaml: Bool
    private let newline: String
    private var start: Int?
    private var fields: [Int] = []
    private var extensions: Int?
    private var indent = "  "
    private(set) var address: String?
    private(set) var enabled = true

    static func local(_ address: String) -> Bool {
        guard let url = URLComponents(string: address), let host = url.host else { return false }
        return ["127.0.0.1", "localhost", "[::1]"].contains(host) && url.scheme == "http" && url.path == "/mcp"
    }

    private var urlLine: Int?
    private var enabledLine: Int?
    private var multiline = false
    /// The app's own limits on which of our tools it may use.
    private var allowed: String?, blocked: String?
    var isLimited: Bool { allowed.map { !$0.contains("\"create_widget\"") && !$0.contains("'create_widget'") } ?? false || blocked?.contains("create_widget") == true }

    init(_ data: Data, yaml: Bool) throws {
        guard let text = String(data: data, encoding: .utf8) else { throw SetupError.invalid }
        self.yaml = yaml
        // One kind of line ending only. With a mix, a comment would seem to reach past its own line
        // and hide the server below it, which removing ours would then take along.
        let bytes = Array(data), feeds = bytes.filter { $0 == 10 }.count, returns = bytes.filter { $0 == 13 }.count
        let pairs = zip(bytes, bytes.dropFirst()).filter { $0 == 13 && $1 == 10 }.count
        guard returns == pairs, pairs == 0 || pairs == feeds,
              !yaml || !text.unicodeScalars.contains(where: { ["\u{85}", "\u{2028}", "\u{2029}"].contains($0) }) else { throw SetupError.invalid }
        newline = pairs > 0 ? "\r\n" : "\n"
        lines = text.components(separatedBy: newline)
        var inside = false, inExtensions = false, nested = false
        var childIndent: Int?
        var list: WritableKeyPath<ServerBlock, String?>?
        for (i, line) in lines.enumerated() {
            let item = line.trimmingCharacters(in: .whitespaces)
            if item.isEmpty || item.hasPrefix("#") { continue }
            let raw = String(item.prefix { $0 != "#" }).trimmingCharacters(in: .whitespaces)
            if yaml {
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
            } else {
                // A table-looking line can be part of a multiline string.
                if item.contains("\"\"\"") || item.contains("'''") { throw SetupError.invalid }
                if raw.hasPrefix("[") {
                    let header = raw.replacingOccurrences(of: #"\s*([.\[\]])\s*"#, with: "$1", options: .regularExpression)
                    let server = #"^\[(?:mcp_servers|"mcp_servers"|'mcp_servers')\.(?:w1dget|"w1dget"|'w1dget')"#
                    inside = header.range(of: server + #"\]$"#, options: .regularExpression) != nil
                    nested = header.range(of: server + #"\."#, options: .regularExpression) != nil
                    if inside {
                        guard start == nil else { throw SetupError.invalid }
                        start = i
                    } else if nested {
                        fields.append(i)
                    } else if header.hasPrefix("[[mcp_servers.w1dget") { throw SetupError.conflict }
                    continue
                }
                if !inside && !nested {
                    if raw.range(of: #"^(mcp_servers|w1dget)\s*[.=]"#, options: .regularExpression) != nil { throw SetupError.conflict }
                    continue
                }
            }
            guard inside || nested else { continue }
            fields.append(i)
            if !yaml, !nested {
                if raw.hasPrefix("enabled_tools") { list = \.allowed; allowed = "" } else if raw.hasPrefix("disabled_tools") { list = \.blocked; blocked = "" }
                if let now = list {
                    self[keyPath: now]? += raw
                    if raw.hasSuffix("]") { list = nil }
                }
            }
            let parts = raw.split(separator: yaml ? ":" : "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { multiline = true; continue }
            let key = parts[0].trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            let value = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if !yaml && (parts[1].hasPrefix("[") && !parts[1].hasSuffix("]") || parts[1].hasPrefix("{") && !parts[1].hasSuffix("}")) {
                multiline = true
            }
            guard !nested else { continue }
            if key == (yaml ? "uri" : "url") {
                guard address == nil, Self.local(value) else { throw SetupError.conflict }
                address = value
                urlLine = i
            } else if key == "enabled" {
                guard enabledLine == nil, ["true", "false"].contains(value) else { throw SetupError.invalid }
                enabled = value == "true"
                enabledLine = i
            } else if yaml && ((key == "name" && value != "w1dget") || (key == "type" && value != "streamable_http")) {
                throw SetupError.conflict
            }
        }
        if (start != nil || !fields.isEmpty) && address == nil { throw SetupError.conflict }
    }

    func updating(_ endpoint: String?, cli: URL?, app: String, path: String?, existing: Data?) throws -> Data {
        if let existing { try validate(existing, cli: cli, app: app, path: path) }
        var result = lines
        if let endpoint, let urlLine, let address {
            // Keep the user's timeouts, comments, tool allowlists and approval choices.
            func replace(_ index: Int, _ old: String, _ new: String) throws {
                guard let range = result[index].range(of: old) else { throw SetupError.invalid }
                result[index].replaceSubrange(range, with: new)
            }
            try replace(urlLine, address, endpoint)
            if !enabled, let enabledLine { try replace(enabledLine, "false", "true") }
        } else if let endpoint {
            if yaml {
                if extensions == nil {
                    if result.last == "" { result.removeLast() }
                    result += ["extensions:", ""]
                }
                let index = extensions ?? (result.count - 2)
                result[index] = result[index].replacingOccurrences(of: "extensions: {}", with: "extensions:")
                let entry = ["w1dget:", "  type: streamable_http", "  name: w1dget", "  enabled: true", "  uri: \"\(endpoint)\""]
                result.insert(contentsOf: entry.map { indent + $0 }, at: index + 1)
            } else {
                if result.last == "" { result.removeLast() }
                result += ["[mcp_servers.w1dget]", "url = \"\(endpoint)\"", ""]
            }
        } else if let start {
            guard !multiline else { throw SetupError.invalid }
            for i in ([start] + fields).sorted(by: >) { result.remove(at: i) }
            if yaml, let index = extensions {
                let next = result.dropFirst(index + 1).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
                if next?.first != " " { result[index] = result[index].replacingOccurrences(of: "extensions:", with: "extensions: {}") }
            }
        }
        let updated = Data(result.joined(separator: newline).utf8)
        if existing != nil || yaml { try validate(updated, cli: cli, app: app, path: path) }
        return updated
    }

    /// The CLI's own parser validates TOML without rewriting it. A private
    /// working directory and HOME keep project settings and sign-ins out.
    private func validate(_ data: Data, cli: URL?, app: String, path: String?) throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("w1dget-config-\(UUID().uuidString)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: folder) }
        let process = Process()
        process.environment = ["HOME": folder.path, "CFFIXED_USER_HOME": folder.path,
                               "PATH": path ?? "/usr/bin:/bin", "CI": "1", "NO_COLOR": "1"]
        process.currentDirectoryURL = folder
        process.standardOutput = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        if yaml {
            // macOS ships Psych. Parse syntax only, never instantiate YAML objects.
            let ruby = "/usr/bin/ruby"
            guard fm.isExecutableFile(atPath: ruby) else { throw SetupError.validation }
            process.executableURL = URL(fileURLWithPath: ruby)
            process.arguments = ["--disable=gems", "-rpsych", "-e", """
            docs = Psych.parse_stream(STDIN.read).children
            exit 1 if docs.length > 1
            root = docs.first&.root
            exit 1 if root && !root.mapping?
            def check(node)
              return unless node
              # Taking our entry out could leave a reference without its target.
              exit 1 if node.alias? || (node.respond_to?(:anchor) && node.anchor)
              if node.mapping?
                keys = node.children.each_slice(2).map { |key, _| key.value }
                exit 1 if keys.uniq.length != keys.length
              end
              node.children&.each { |child| check(child) }
            end
            check(root)
            """]
            let file = folder.appendingPathComponent("config.yaml")
            try SettingsFile.save(data, to: file, replacing: nil)
            process.standardInput = try FileHandle(forReadingFrom: file)
        } else {
            guard let cli else { throw SetupError.validation }
            let dir = folder.appendingPathComponent("." + app)
            try fm.createDirectory(at: dir, withIntermediateDirectories: false)
            try SettingsFile.save(data, to: dir.appendingPathComponent("config.toml"), replacing: nil)
            process.executableURL = cli
            process.arguments = ["mcp", "list", "--json"]
        }
        // Grok exits successfully even on malformed TOML, but emits a diagnostic.
        let errors = Pipe()
        process.standardError = errors
        try process.run()
        let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: deadline)
        defer { deadline.cancel() }
        var diagnostic = false
        while !errors.fileHandleForReading.availableData.isEmpty { diagnostic = true }
        process.waitUntilExit()
        guard process.terminationStatus == 0, app != "grok" || !diagnostic else { throw SetupError.invalid }
    }
}
