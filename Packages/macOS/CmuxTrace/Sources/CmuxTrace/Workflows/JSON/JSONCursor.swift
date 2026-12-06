/// The byte-level reader behind ``JSONParser``: one pass, no backtracking.
struct JSONCursor {
    private let bytes: UnsafeBufferPointer<UInt8>
    private let maxDepth: Int
    private(set) var offset = 0

    init(bytes: UnsafeBufferPointer<UInt8>, maxDepth: Int) {
        self.bytes = bytes
        self.maxDepth = maxDepth
    }

    var isAtEnd: Bool { offset >= bytes.count }

    mutating func skipWhitespace() {
        while offset < bytes.count {
            switch bytes[offset] {
            case 0x20, 0x09, 0x0A, 0x0D: offset += 1
            default: return
            }
        }
    }

    mutating func readValue(depth: Int) throws -> JSONValue {
        guard offset < bytes.count else { throw failure() }
        switch bytes[offset] {
        case UInt8(ascii: "{"): return .object(try readObject(depth: depth + 1))
        case UInt8(ascii: "["): return .array(try readArray(depth: depth + 1))
        case UInt8(ascii: "\""): return .string(try readString())
        case UInt8(ascii: "t"): try expect("true"); return .bool(true)
        case UInt8(ascii: "f"): try expect("false"); return .bool(false)
        case UInt8(ascii: "n"): try expect("null"); return .null
        default: return .number(try readNumber())
        }
    }

    private mutating func readObject(depth: Int) throws -> JSONObject {
        guard depth <= maxDepth else { throw failure() }
        offset += 1
        var object = JSONObject()
        skipWhitespace()
        if peek(UInt8(ascii: "}")) {
            offset += 1
            return object
        }
        while true {
            skipWhitespace()
            guard peek(UInt8(ascii: "\"")) else { throw failure() }
            let key = try readString()
            skipWhitespace()
            guard peek(UInt8(ascii: ":")) else { throw failure() }
            offset += 1
            skipWhitespace()
            object[key] = try readValue(depth: depth)
            skipWhitespace()
            if peek(UInt8(ascii: ",")) {
                offset += 1
            } else if peek(UInt8(ascii: "}")) {
                offset += 1
                return object
            } else {
                throw failure()
            }
        }
    }

    private mutating func readArray(depth: Int) throws -> [JSONValue] {
        guard depth <= maxDepth else { throw failure() }
        offset += 1
        var elements: [JSONValue] = []
        skipWhitespace()
        if peek(UInt8(ascii: "]")) {
            offset += 1
            return elements
        }
        while true {
            skipWhitespace()
            elements.append(try readValue(depth: depth))
            skipWhitespace()
            if peek(UInt8(ascii: ",")) {
                offset += 1
            } else if peek(UInt8(ascii: "]")) {
                offset += 1
                return elements
            } else {
                throw failure()
            }
        }
    }

    /// Reads a string literal; the cursor sits on its opening quote.
    private mutating func readString() throws -> String {
        offset += 1
        var units: [UInt16] = []
        var runStart = offset
        while true {
            guard offset < bytes.count else { throw failure() }
            let byte = bytes[offset]
            if byte == UInt8(ascii: "\"") {
                defer { offset += 1 }
                // Without escapes the string is one UTF-8 run: decoding it directly gives the same text
                // as the UTF-16 path, which only escapes need (a lone surrogate becomes U+FFFD).
                if units.isEmpty {
                    return String(decoding: UnsafeBufferPointer(rebasing: bytes[runStart..<offset]), as: UTF8.self)
                }
                appendUTF8(from: runStart, to: offset, into: &units)
                return String(decoding: units, as: UTF16.self)
            }
            if byte < 0x20 { throw failure() }
            if byte == UInt8(ascii: "\\") {
                appendUTF8(from: runStart, to: offset, into: &units)
                offset += 1
                units.append(try readEscape())
                runStart = offset
                continue
            }
            offset += 1
        }
    }

    private mutating func readEscape() throws -> UInt16 {
        guard offset < bytes.count else { throw failure() }
        let byte = bytes[offset]
        offset += 1
        switch byte {
        case UInt8(ascii: "\""): return 0x22
        case UInt8(ascii: "\\"): return 0x5C
        case UInt8(ascii: "/"): return 0x2F
        case UInt8(ascii: "b"): return 0x08
        case UInt8(ascii: "f"): return 0x0C
        case UInt8(ascii: "n"): return 0x0A
        case UInt8(ascii: "r"): return 0x0D
        case UInt8(ascii: "t"): return 0x09
        case UInt8(ascii: "u"):
            var value: UInt16 = 0
            for _ in 0..<4 {
                guard offset < bytes.count, let digit = hexValue(bytes[offset]) else { throw failure() }
                value = value << 4 | UInt16(digit)
                offset += 1
            }
            return value
        default:
            throw failure()
        }
    }

    private func appendUTF8(from start: Int, to end: Int, into units: inout [UInt16]) {
        guard end > start else { return }
        let slice = UnsafeBufferPointer(rebasing: bytes[start..<end])
        units.append(contentsOf: String(decoding: slice, as: UTF8.self).utf16)
    }

    /// Reads a number with the JSON grammar `-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?`.
    private mutating func readNumber() throws -> Double {
        let start = offset
        if peek(UInt8(ascii: "-")) { offset += 1 }
        if peek(UInt8(ascii: "0")) {
            offset += 1
        } else {
            guard readDigits() > 0 else { throw failure() }
        }
        if peek(UInt8(ascii: ".")) {
            offset += 1
            guard readDigits() > 0 else { throw failure() }
        }
        if peek(UInt8(ascii: "e")) || peek(UInt8(ascii: "E")) {
            offset += 1
            if peek(UInt8(ascii: "+")) || peek(UInt8(ascii: "-")) { offset += 1 }
            guard readDigits() > 0 else { throw failure() }
        }
        let literal = String(decoding: UnsafeBufferPointer(rebasing: bytes[start..<offset]), as: UTF8.self)
        guard let value = Double(literal) else { throw failure() }
        return value
    }

    private mutating func readDigits() -> Int {
        let start = offset
        while offset < bytes.count, bytes[offset] >= UInt8(ascii: "0"), bytes[offset] <= UInt8(ascii: "9") {
            offset += 1
        }
        return offset - start
    }

    private mutating func expect(_ literal: StaticString) throws {
        let count = literal.utf8CodeUnitCount
        guard offset + count <= bytes.count else { throw failure() }
        let expected = UnsafeBufferPointer(start: literal.utf8Start, count: count)
        for index in 0..<count where bytes[offset + index] != expected[index] {
            throw failure()
        }
        offset += count
    }

    private func peek(_ byte: UInt8) -> Bool {
        offset < bytes.count && bytes[offset] == byte
    }

    private func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return byte - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): return byte - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): return byte - UInt8(ascii: "A") + 10
        default: return nil
        }
    }

    private func failure() -> JSONParser.SyntaxError {
        JSONParser.SyntaxError(offset: offset)
    }
}
