public import Foundation

/// Parses JSON text into a ``JSONValue``, keeping object keys in document order.
///
/// Follows `JSON.parse`: strict RFC 8259 syntax, numbers as doubles, a duplicate key keeps its
/// first position with its last value. Lone UTF-16 surrogates in `\u` escapes, which Swift strings
/// cannot hold, become U+FFFD. Nesting deeper than ``maxDepth`` is rejected instead of exhausting
/// the stack.
public struct JSONParser: Sendable {
    /// Why a text is not valid JSON.
    public struct SyntaxError: Error, Sendable, Equatable {
        /// Byte offset where parsing stopped.
        public let offset: Int
    }

    /// Deepest array or object nesting accepted.
    public let maxDepth: Int

    /// Creates a parser.
    /// - Parameter maxDepth: Deepest nesting accepted.
    public init(maxDepth: Int = 512) {
        self.maxDepth = maxDepth
    }

    /// Parses UTF-8 JSON text.
    /// - Throws: ``SyntaxError`` when the text is not a single valid JSON value.
    public func parse(_ text: String) throws -> JSONValue {
        var copy = text
        return try copy.withUTF8 { try parse(bytes: $0) }
    }

    /// Parses UTF-8 JSON data.
    /// - Throws: ``SyntaxError`` when the data is not a single valid JSON value.
    public func parse(_ data: Data) throws -> JSONValue {
        try data.withUnsafeBytes { raw in
            try parse(bytes: raw.bindMemory(to: UInt8.self))
        }
    }

    private func parse(bytes: UnsafeBufferPointer<UInt8>) throws -> JSONValue {
        var cursor = JSONCursor(bytes: bytes, maxDepth: maxDepth)
        cursor.skipWhitespace()
        let value = try cursor.readValue(depth: 0)
        cursor.skipWhitespace()
        guard cursor.isAtEnd else { throw SyntaxError(offset: cursor.offset) }
        return value
    }
}
