import Foundation

/// A byte-level reader and editor for the top-level members of a settings.json, so an edit changes only the
/// bytes it means to and leaves key order, indentation, and everything else as the user wrote it.
///
/// It scans UTF-8 bytes by offset. Structural characters are ASCII and UTF-8 continuation bytes never are, so a
/// scan can't split a character, which a `Character` walk could (a combining mark merges into a quote).
/// Every editing function expects text that `validate` accepted as an object.
enum SettingsJSON {
    struct Member: Equatable {
        var key: String
        /// The key's opening quote.
        var start: Int
        /// After the key's closing quote.
        var keyEnd: Int
        var valueStart: Int
        /// Exclusive.
        var valueEnd: Int
    }

    /// Where the text stops being strict JSON, as the 1-based line and column of the offending byte.
    struct Invalid: Equatable {
        var line: Int?
        var column: Int?

        /// "line 12, column 3", or nil when the problem has no place in the text.
        var location: String? {
            guard let line, let column else { return nil }
            return "line \(line), column \(column)"
        }
    }

    private static let space: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D]
    private static let quote = UInt8(ascii: "\""), backslash = UInt8(ascii: "\\")
    private static let open = UInt8(ascii: "{"), close = UInt8(ascii: "}")
    private static let comma = UInt8(ascii: ","), colon = UInt8(ascii: ":")

    // MARK: Validation

    /// Strict JSON, as Claude Code reads settings: no comments and no trailing commas, which Foundation's
    /// parser lets through. The top level must be an object. Nil when the text is fine.
    static func validate(_ bytes: [UInt8]) -> Invalid? {
        guard let start = root(bytes) else {
            let first = skipSpace(bytes, bomLength(bytes))
            // Empty or a non-object: there is no single byte to blame, except stray text.
            return first < bytes.count ? position(bytes, first) : Invalid(line: nil, column: nil)
        }
        var parser = Parser(bytes: bytes)
        if let failure = parser.parseValue(at: start, depth: 0) { return position(bytes, failure) }
        let end = skipSpace(bytes, parser.index)
        return end == bytes.count ? nil : position(bytes, end)
    }

    private static func position(_ bytes: [UInt8], _ offset: Int) -> Invalid {
        var line = 1
        var lineStart = 0
        for index in 0..<min(offset, bytes.count) where bytes[index] == 0x0A {
            line += 1
            lineStart = index + 1
        }
        // Columns count characters, so continuation bytes don't advance one.
        let column = bytes[lineStart..<min(offset, bytes.count)].filter { $0 & 0xC0 != 0x80 }.count + 1
        return Invalid(line: line, column: column)
    }

    private struct Parser {
        let bytes: [UInt8]
        var index = 0

        init(bytes: [UInt8]) {
            self.bytes = bytes
        }

        /// Returns the offset of the first bad byte, or nil with `index` after the value.
        mutating func parseValue(at start: Int, depth: Int) -> Int? {
            guard depth < 256 else { return start }
            var i = SettingsJSON.skipSpace(bytes, start)
            guard i < bytes.count else { return i }
            switch bytes[i] {
            case SettingsJSON.open:
                i = SettingsJSON.skipSpace(bytes, i + 1)
                if i < bytes.count, bytes[i] == SettingsJSON.close { index = i + 1; return nil }
                while true {
                    i = SettingsJSON.skipSpace(bytes, i)
                    guard i < bytes.count, bytes[i] == SettingsJSON.quote else { return i }
                    if let bad = parseString(at: i) { return bad }
                    i = SettingsJSON.skipSpace(bytes, index)
                    guard i < bytes.count, bytes[i] == SettingsJSON.colon else { return i }
                    if let bad = parseValue(at: i + 1, depth: depth + 1) { return bad }
                    i = SettingsJSON.skipSpace(bytes, index)
                    guard i < bytes.count else { return i }
                    if bytes[i] == SettingsJSON.close { index = i + 1; return nil }
                    guard bytes[i] == SettingsJSON.comma else { return i }
                    i += 1
                }
            case UInt8(ascii: "["):
                i = SettingsJSON.skipSpace(bytes, i + 1)
                if i < bytes.count, bytes[i] == UInt8(ascii: "]") { index = i + 1; return nil }
                while true {
                    if let bad = parseValue(at: i, depth: depth + 1) { return bad }
                    i = SettingsJSON.skipSpace(bytes, index)
                    guard i < bytes.count else { return i }
                    if bytes[i] == UInt8(ascii: "]") { index = i + 1; return nil }
                    guard bytes[i] == SettingsJSON.comma else { return i }
                    i += 1
                }
            case SettingsJSON.quote:
                return parseString(at: i)
            case UInt8(ascii: "t"): return parseWord("true", at: i)
            case UInt8(ascii: "f"): return parseWord("false", at: i)
            case UInt8(ascii: "n"): return parseWord("null", at: i)
            default: return parseNumber(at: i)
            }
        }

        mutating func parseWord(_ word: String, at start: Int) -> Int? {
            let letters = Array(word.utf8)
            guard start + letters.count <= bytes.count, Array(bytes[start..<start + letters.count]) == letters else { return start }
            index = start + letters.count
            return nil
        }

        mutating func parseString(at start: Int) -> Int? {
            var i = start + 1
            while i < bytes.count {
                switch bytes[i] {
                case SettingsJSON.quote:
                    index = i + 1
                    return nil
                case SettingsJSON.backslash:
                    guard i + 1 < bytes.count else { return i }
                    if bytes[i + 1] == UInt8(ascii: "u") {
                        let digits = bytes[min(i + 2, bytes.count)..<min(i + 6, bytes.count)]
                        guard digits.count == 4, digits.allSatisfy({ Self.isHex($0) }) else { return i }
                        i += 6
                    } else {
                        guard "\"\\/bfnrt".utf8.contains(bytes[i + 1]) else { return i }
                        i += 2
                    }
                case 0..<0x20:
                    return i
                default:
                    i += 1
                }
            }
            return bytes.count
        }

        static func isHex(_ byte: UInt8) -> Bool {
            (0x30...0x39).contains(byte) || (0x41...0x46).contains(byte) || (0x61...0x66).contains(byte)
        }

        mutating func parseNumber(at start: Int) -> Int? {
            var i = start
            func digits() -> Bool {
                let before = i
                while i < bytes.count, (0x30...0x39).contains(bytes[i]) { i += 1 }
                return i > before
            }
            if i < bytes.count, bytes[i] == UInt8(ascii: "-") { i += 1 }
            guard i < bytes.count else { return i }
            if bytes[i] == UInt8(ascii: "0") {
                i += 1
            } else if !digits() {
                return i
            }
            if i < bytes.count, bytes[i] == UInt8(ascii: ".") {
                i += 1
                if !digits() { return i }
            }
            if i < bytes.count, bytes[i] == UInt8(ascii: "e") || bytes[i] == UInt8(ascii: "E") {
                i += 1
                if i < bytes.count, bytes[i] == UInt8(ascii: "+") || bytes[i] == UInt8(ascii: "-") { i += 1 }
                if !digits() { return i }
            }
            index = i
            return nil
        }
    }

    // MARK: Scanning

    private static func bomLength(_ bytes: [UInt8]) -> Int {
        bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
    }

    private static func skipSpace(_ bytes: [UInt8], _ start: Int) -> Int {
        var i = start
        while i < bytes.count, space.contains(bytes[i]) { i += 1 }
        return i
    }

    /// The offset of the root object's `{`, after a UTF-8 byte order mark and whitespace. Nil when the text isn't an object.
    static func root(_ bytes: [UInt8]) -> Int? {
        let i = skipSpace(bytes, bomLength(bytes))
        return i < bytes.count && bytes[i] == open ? i : nil
    }

    /// The offset after the closing quote of the string that opens at `start`.
    static func stringEnd(_ bytes: [UInt8], _ start: Int) -> Int {
        var i = start + 1
        while i < bytes.count {
            if bytes[i] == backslash {
                i += 2
            } else if bytes[i] == quote {
                return i + 1
            } else {
                i += 1
            }
        }
        return bytes.count
    }

    /// The offset after the value that starts at `start`.
    static func valueEnd(_ bytes: [UInt8], _ start: Int) -> Int {
        guard start < bytes.count else { return start }
        switch bytes[start] {
        case quote:
            return stringEnd(bytes, start)
        case open, UInt8(ascii: "["):
            var depth = 0
            var i = start
            while i < bytes.count {
                switch bytes[i] {
                case quote:
                    i = stringEnd(bytes, i)
                    continue
                case open, UInt8(ascii: "["):
                    depth += 1
                case close, UInt8(ascii: "]"):
                    depth -= 1
                    if depth == 0 { return i + 1 }
                default:
                    break
                }
                i += 1
            }
            return bytes.count
        default:
            var i = start
            while i < bytes.count, bytes[i] != comma, bytes[i] != close, bytes[i] != UInt8(ascii: "]"), !space.contains(bytes[i]) { i += 1 }
            return i
        }
    }

    /// The members of the object whose `{` is at `objectAt`, in order.
    static func members(_ bytes: [UInt8], objectAt: Int) -> [Member] {
        var found: [Member] = []
        var i = objectAt + 1
        while true {
            i = skipSpace(bytes, i)
            guard i < bytes.count, bytes[i] == quote else { return found }
            let keyEnd = stringEnd(bytes, i)
            guard let key = try? JSONDecoder().decode(String.self, from: Data(bytes[i..<keyEnd])) else { return found }
            var v = skipSpace(bytes, keyEnd)
            guard v < bytes.count, bytes[v] == colon else { return found }
            v = skipSpace(bytes, v + 1)
            let end = valueEnd(bytes, v)
            found.append(Member(key: key, start: i, keyEnd: keyEnd, valueStart: v, valueEnd: end))
            i = skipSpace(bytes, end)
            guard i < bytes.count, bytes[i] == comma else { return found }
            i += 1
        }
    }

    // MARK: Style

    /// How the file lays out its members, so an inserted one looks like the rest.
    struct Style: Equatable {
        var newline: String
        /// The first member's indentation. Nil for a file written on one line.
        var indent: String?
        /// What sits between a key and its value: `": "`, `" : "`, or `":"`.
        var separator: String

        static let standard = Style(newline: "\n", indent: "  ", separator: ": ")
    }

    static func style(_ bytes: [UInt8], root: Int, members: [Member]) -> Style {
        var crlf = false
        for i in 0..<max(bytes.count - 1, 0) where bytes[i] == 0x0D && bytes[i + 1] == 0x0A {
            crlf = true
            break
        }
        let newline = crlf ? "\r\n" : "\n"
        guard let first = members.first else { return Style(newline: newline, indent: "  ", separator: ": ") }
        let separator = String(decoding: bytes[first.keyEnd..<first.valueStart], as: UTF8.self)
        var lineStart = first.start
        while lineStart > root + 1, bytes[lineStart - 1] != 0x0A { lineStart -= 1 }
        let indentBytes = bytes[lineStart..<first.start]
        let onOwnLine = lineStart > root + 1 && indentBytes.allSatisfy { $0 == 0x20 || $0 == 0x09 }
        return Style(newline: newline, indent: onOwnLine ? String(decoding: indentBytes, as: UTF8.self) : nil, separator: separator)
    }

    // MARK: Edits

    private static func text(_ bytes: [UInt8]) -> String {
        String(decoding: bytes, as: UTF8.self)
    }

    /// `text` with bytes `[a, b)` replaced.
    static func replacing(_ bytes: [UInt8], _ a: Int, _ b: Int, with value: String) -> String {
        text(Array(bytes[..<a]) + Array(value.utf8) + Array(bytes[b...]))
    }

    /// `text` with a `"key": value` member added after the last one, or as the only one.
    static func inserting(_ bytes: [UInt8], root: Int, members: [Member], key: String, value: String, style: Style) -> String {
        let name = literal(key)
        guard let last = members.last else {
            // An empty object: the members go between the braces, on their own lines.
            let close = skipSpace(bytes, root + 1)
            let indent = style.indent ?? "  "
            return replacing(bytes, root + 1, close, with: "\(style.newline)\(indent)\(name)\(style.separator)\(value)\(style.newline)")
        }
        let addition: String
        if let indent = style.indent {
            addition = ",\(style.newline)\(indent)\(name)\(style.separator)\(value)"
        } else {
            addition = ",\(name)\(style.separator)\(value)"
        }
        return replacing(bytes, last.valueEnd, last.valueEnd, with: addition)
    }

    /// `text` without the member at `index`.
    static func removing(_ bytes: [UInt8], root: Int, members: [Member], at index: Int) -> String {
        let member = members[index]
        if members.count == 1 {
            let close = skipSpace(bytes, member.valueEnd)
            return replacing(bytes, root + 1, close, with: "")
        }
        if index < members.count - 1 {
            return replacing(bytes, member.start, members[index + 1].start, with: "")
        }
        return replacing(bytes, members[index - 1].valueEnd, member.valueEnd, with: "")
    }

    /// A string as a JSON literal, with slashes left alone.
    static func literal(_ string: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(string) else { return "\"\"" }
        return String(decoding: data, as: UTF8.self)
    }

    /// A `statusLine` object: `type` and `command`, laid out like the file.
    static func commandObject(_ command: String, style: Style) -> String {
        let value = literal(command)
        guard let indent = style.indent else {
            return "{\"type\"\(style.separator)\"command\",\"command\"\(style.separator)\(value)}"
        }
        let inner = indent + indent
        let n = style.newline
        return "{\(n)\(inner)\"type\"\(style.separator)\"command\",\(n)\(inner)\"command\"\(style.separator)\(value)\(n)\(indent)}"
    }
}
