import Foundation

/// JSON and JSONC in the editors' settings. Keep the ranges in the original UTF-8
/// bytes so comments, formatting and unrelated values never need re-encoding.
struct AgentJSON {
    typealias Object = [String: Any]
    private let bytes: [UInt8]
    var data: Data { Data(bytes) }
    private let members: [String: Member]
    let object: Object
    private let open: Int

    private struct Member {
        let start: Int
        let value: Range<Int>
        let before, after: Int?
    }

    init(_ data: Data, comments: Bool = false) throws {
        var parser = Parser(bytes: Array(data), comments: comments)
        if parser.bytes.starts(with: [239, 187, 191]) { parser.index = 3 }
        try parser.space()
        open = parser.index + 1
        object = try parser.dictionary(depth: 0)
        try parser.space()
        guard parser.index == data.count else { throw SetupError.invalid }
        bytes = parser.bytes
        members = parser.members
    }

    func child(_ key: String) throws -> AgentJSON? {
        guard let member = members[key] else { return nil }
        return try AgentJSON(Data(bytes[member.value]), comments: true)
    }

    func setting(_ key: String, to value: Data?) -> Data {
        var result = bytes
        if let m = members[key] {
            if let value {
                result.replaceSubrange(m.value, with: value)
            } else {
                if let comma = m.after { result.remove(at: comma) }
                let start = m.before == nil && bytes[open..<m.start].allSatisfy(Self.whitespace) ? open : m.start
                result.removeSubrange(start..<m.value.upperBound)
                if m.after == nil, let comma = m.before { result.remove(at: comma) }
            }
        } else if let value {
            // Leave leading comments attached to the original first member.
            var field = Array(bytes[open...].prefix(while: Self.whitespace))
            field += Array("\"\(key)\": ".utf8) + value
            if !members.isEmpty { field.append(44) }
            result.insert(contentsOf: field, at: open)
        }
        return Data(result)
    }

    private static func whitespace(_ c: UInt8) -> Bool { [9, 10, 13, 32].contains(c) }

    private struct Parser {
        let bytes: [UInt8]
        let comments: Bool
        var members: [String: Member] = [:]
        var index = 0
        var byte: UInt8? { index < bytes.count ? bytes[index] : nil }

        mutating func take(_ c: UInt8) -> Bool {
            guard byte == c else { return false }
            index += 1
            return true
        }

        mutating func space() throws {
            while let c = byte {
                if AgentJSON.whitespace(c) { index += 1; continue }
                guard comments, take(47) else { break }
                if take(47) {
                    while let c = byte, c != 10, c != 13 { index += 1 }
                } else if take(42) {
                    while true {
                        guard byte != nil else { throw SetupError.invalid }
                        if take(42) { if take(47) { break } } else { index += 1 }
                    }
                } else { throw SetupError.invalid }
            }
        }

        mutating func scalar() throws -> Any {
            let start = index
            if take(34) {
                while !take(34) {
                    _ = take(92)
                    index += 1
                    guard index < bytes.count else { throw SetupError.invalid }
                }
            } else {
                while let c = byte, ![9, 10, 13, 32, 44, 47, 93, 125].contains(c) { index += 1 }
            }
            guard start < index,
                  let value = try? JSONSerialization.jsonObject(with: Data(bytes[start..<index]), options: .fragmentsAllowed),
                  !(value is [Any]), !(value is Object) else { throw SetupError.invalid }
            return value
        }

        mutating func dictionary(depth: Int) throws -> Object {
            guard depth < 100, take(123) else { throw SetupError.invalid }
            var output: Object = [:]
            var comma: Int?
            try space()
            while !take(125) {
                let start = index
                guard byte == 34, let key = try scalar() as? String, output[key] == nil else { throw SetupError.invalid }
                try space()
                guard take(58) else { throw SetupError.invalid }
                try space()
                let position = index
                output[key] = try value(depth: depth + 1)
                let range = position..<index
                try space()
                let next = take(44) ? index - 1 : nil
                if depth == 0 { members[key] = Member(start: start, value: range, before: comma, after: next) }
                comma = next
                try space()
                if next == nil && byte != 125 || next != nil && byte == 125 && !comments { throw SetupError.invalid }
            }
            return output
        }

        mutating func value(depth: Int) throws -> Any {
            guard depth < 100 else { throw SetupError.invalid }
            if byte == 123 { return try dictionary(depth: depth) }
            if take(91) {
                var array: [Any] = []
                try space()
                while !take(93) {
                    array.append(try value(depth: depth + 1))
                    try space()
                    if take(44) {
                        try space()
                        if byte == 93 && !comments { throw SetupError.invalid }
                    } else if byte != 93 { throw SetupError.invalid }
                }
                return array
            }
            return try scalar()
        }
    }
}
