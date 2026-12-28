import Foundation

/// W1dget's own table in a TOML settings file (Codex, Grok). Reads the real structure byte by byte,
/// so text inside strings and comments is never taken for a table, and touches nothing else.
struct TOMLBlock: ServerBlock {
    private static let ours = ["mcp_servers", "w1dget"]

    /// One header or one key with its value.
    private struct Entry {
        /// Whole lines, with the line ending.
        var lines: Range<Int>
        var path: [String]
        /// The table it stands in, or the header itself.
        var table: [String]
        var value: Range<Int>?
        var isArray = false
        var isOurs: Bool { path.starts(with: TOMLBlock.ours) }
    }

    private let bytes: [UInt8]
    private let entries: [Entry]
    private let url, enabledValue: Entry?
    let address: String?
    let enabled: Bool
    let isLimited: Bool

    init(_ data: Data) throws {
        guard String(data: data, encoding: .utf8) != nil else { throw SetupError.invalid }
        var reader = Reader(bytes: Array(data))
        let entries = try reader.entries()
        (bytes, self.entries) = (reader.bytes, entries)

        let mine = entries.filter(\.isOurs)
        let headers = mine.filter { $0.value == nil }
        // Written in a way we never write it: `mcp_servers = {...}`, `w1dget.url = ...`, `[[...]]`.
        guard !entries.contains(where: { ($0.path == ["mcp_servers"] && $0.value != nil) || ($0.path.first == "mcp_servers" && $0.isArray) }),
              mine.allSatisfy({ $0.table.starts(with: Self.ours) }),
              headers.filter({ $0.path == Self.ours }).count == (mine.isEmpty ? 0 : 1) else { throw SetupError.conflict }
        func find(_ key: String) throws -> Entry? {
            let all = mine.filter { $0.path == Self.ours + [key] && $0.value != nil }
            guard all.count < 2 else { throw SetupError.invalid }
            return all.first
        }
        url = try find("url")
        address = try url.map { try reader.string($0.value!) }
        guard mine.isEmpty || address.map(isLocal) == true else { throw SetupError.conflict }
        enabledValue = try find("enabled")
        enabled = try enabledValue.map { entry in
            switch String(decoding: reader.bytes[entry.value!], as: UTF8.self) {
            case "true": true
            case "false": false
            default: throw SetupError.invalid
            }
        } ?? true
        let allowed = try find("enabled_tools").map { try reader.strings($0.value!) }
        let blocked = try find("disabled_tools").map { try reader.strings($0.value!) }
        isLimited = allowed.map { !$0.contains("create_widget") } ?? false || blocked?.contains("create_widget") == true
    }

    func updating(_ endpoint: String?, existing: Data?, check: SettingsCheck) throws -> Data {
        if existing != nil { try check.toml(Data(bytes)) }
        var result = bytes
        if let endpoint, let url {
            // From the back, so that the places found stay right. Timeouts, limits and approvals stay.
            var changes = [(url.value!.lowerBound + 1 ..< url.value!.upperBound - 1, endpoint)]
            if !enabled, let enabledValue { changes.append((enabledValue.value!, "true")) }
            for (range, text) in changes.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) { result.replaceSubrange(range, with: text.utf8) }
        } else if let endpoint {
            let end = bytes.contains(13) ? "\r\n" : "\n"
            if let last = result.last, last != 10 { result += end.utf8 }
            result += "[mcp_servers.w1dget]\(end)url = \"\(endpoint)\"\(end)".utf8
        } else {
            for entry in entries.reversed() where entry.isOurs { result.removeSubrange(entry.lines) }
        }
        let new = Data(result)
        // Read it again: everything that isn't ours must still be there, byte for byte.
        let after = try TOMLBlock(new)
        guard after.address == endpoint, after.others == others else { throw SetupError.invalid }
        if existing != nil { try check.toml(new) }
        return new
    }

    private var others: [[UInt8]] {
        entries.filter { !$0.isOurs }.map { entry in
            var line = Array(bytes[entry.lines])
            while let last = line.last, last == 10 || last == 13 { line.removeLast() }
            return line
        }
    }

    private struct Reader {
        var bytes: [UInt8]
        var i = 0

        private var byte: UInt8? { i < bytes.count ? bytes[i] : nil }
        private func at(_ offset: Int) -> UInt8? { i + offset < bytes.count ? bytes[i + offset] : nil }

        mutating func entries() throws -> [Entry] {
            var all: [Entry] = [], table: [String] = []
            if bytes.starts(with: [239, 187, 191]) { i = 3 }
            while true {
                let start = i
                blanks()
                guard let first = byte else { return all }
                if first == 35 || first == 10 || first == 13 { try endOfLine(); continue }
                if first == 91 {
                    i += 1
                    let isArray = byte == 91
                    if isArray { i += 1 }
                    table = try path()
                    for _ in 0..<(isArray ? 2 : 1) { try take(93) }
                    try endOfLine()
                    all.append(Entry(lines: start..<i, path: table, table: table, isArray: isArray))
                } else {
                    let key = try path()
                    try take(61)
                    blanks()
                    let from = i
                    try value()
                    let value = from..<i
                    guard !value.isEmpty else { throw SetupError.invalid }
                    try endOfLine()
                    all.append(Entry(lines: start..<i, path: table + key, table: table, value: value))
                }
            }
        }

        private mutating func blanks() { while byte == 32 || byte == 9 { i += 1 } }

        private mutating func take(_ expected: UInt8) throws {
            guard byte == expected else { throw SetupError.invalid }
            i += 1
        }

        private mutating func comment() throws {
            while let c = byte, c != 10 {
                if c == 13 { guard at(1) == 10 else { throw SetupError.invalid }; return }
                i += 1
            }
        }

        private mutating func endOfLine() throws {
            blanks()
            if byte == 35 { try comment() }
            if byte == 13 { i += 1; try take(10) } else if byte != nil { try take(10) }
        }

        private mutating func path() throws -> [String] {
            var keys: [String] = []
            while true {
                blanks()
                let start = i
                if byte == 34 || byte == 39 {
                    try skipString()
                    keys.append(try string(start..<i))
                } else {
                    while let c = byte, (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c) || c == 45 || c == 95 { i += 1 }
                    guard i > start else { throw SetupError.invalid }
                    keys.append(String(decoding: bytes[start..<i], as: UTF8.self))
                }
                blanks()
                guard byte == 46 else { return keys }
                i += 1
            }
        }

        private mutating func skipString() throws {
            guard let quote = byte else { throw SetupError.invalid }
            let isLong = at(1) == quote && at(2) == quote
            i += isLong ? 3 : 1
            while let c = byte {
                if c == 92, quote == 34 { i += 2; continue }
                if c == quote, !isLong { i += 1; return }
                if c == quote, at(1) == quote, at(2) == quote {
                    i += 3
                    // Up to two quotes may stand right before the closing three.
                    for _ in 0..<2 where byte == quote { i += 1 }
                    return
                }
                if c == 10, !isLong { throw SetupError.invalid }
                i += 1
            }
            throw SetupError.invalid
        }

        private mutating func value() throws {
            if byte == 34 || byte == 39 { return try skipString() }
            guard byte == 91 || byte == 123 else {
                while let c = byte, ![10, 13, 35].contains(c) { i += 1 }
                while i > 0, bytes[i - 1] == 32 || bytes[i - 1] == 9 { i -= 1 }
                return
            }
            var open: [UInt8] = []
            repeat {
                switch byte {
                case nil: throw SetupError.invalid
                case 34, 39: try skipString()
                case 35: try comment()
                case 91: open.append(93); i += 1
                case 123: open.append(125); i += 1
                case 93, 125:
                    guard open.popLast() == byte else { throw SetupError.invalid }
                    i += 1
                default: i += 1
                }
            } while !open.isEmpty
        }

        /// A plain one-line string. Escapes are fine in TOML, but nothing we have to understand needs them.
        func string(_ range: Range<Int>) throws -> String {
            let text = bytes[range]
            guard text.count >= 2, let quote = text.first, quote == 34 || quote == 39, text.last == quote else { throw SetupError.conflict }
            let inner = text.dropFirst().dropLast()
            guard !inner.contains(quote), quote == 39 || !inner.contains(92) else { throw SetupError.conflict }
            return String(decoding: inner, as: UTF8.self)
        }

        func strings(_ range: Range<Int>) throws -> [String] {
            guard bytes[range].first == 91 else { throw SetupError.invalid }
            var reader = self, found: [String] = []
            reader.i = range.lowerBound
            while reader.i < range.upperBound {
                switch reader.byte {
                case 34, 39:
                    let start = reader.i
                    try reader.skipString()
                    found.append(try string(start..<reader.i))
                case 35: try reader.comment()
                default: reader.i += 1
                }
            }
            return found
        }
    }
}
