extension String {
    /// The string without leading and trailing JavaScript white space, like `String.prototype.trim`.
    var javaScriptTrimmed: String {
        let scalars = unicodeScalars
        guard let first = scalars.firstIndex(where: { !$0.isJavaScriptWhitespace }),
              let last = scalars.lastIndex(where: { !$0.isJavaScriptWhitespace })
        else { return "" }
        return String(scalars[first...last])
    }

    /// Whether the string is empty once trimmed like `String.prototype.trim`.
    var isJavaScriptBlank: Bool {
        unicodeScalars.allSatisfy(\.isJavaScriptWhitespace)
    }

    /// Length in UTF-16 code units, JavaScript's `length`.
    var utf16Length: Int { utf16.count }

    /// The first `count` UTF-16 code units, like `slice(0, count)`, never ending inside a surrogate pair.
    func utf16Prefix(_ count: Int) -> String {
        guard count < utf16.count else { return self }
        guard count > 0 else { return "" }
        var end = utf16.index(utf16.startIndex, offsetBy: count)
        if UTF16.isTrailSurrogate(utf16[end]) {
            end = utf16.index(before: end)
        }
        return String(utf16[..<end]) ?? String(decoding: Array(utf16[..<end]), as: UTF16.self)
    }

    /// The last `count` UTF-16 code units, like `slice(length - count)`, never starting inside a surrogate pair.
    func utf16Suffix(_ count: Int) -> String {
        guard count < utf16.count else { return self }
        guard count > 0 else { return "" }
        var start = utf16.index(utf16.endIndex, offsetBy: -count)
        if UTF16.isTrailSurrogate(utf16[start]) {
            start = utf16.index(after: start)
        }
        return String(utf16[start...]) ?? String(decoding: Array(utf16[start...]), as: UTF16.self)
    }

    /// Offset, in UTF-16 code units, of the first occurrence of `needle`, like `indexOf`.
    func utf16Offset(of needle: String) -> Int? {
        let haystack = Array(utf16)
        let pattern = Array(needle.utf16)
        guard !pattern.isEmpty else { return 0 }
        guard pattern.count <= haystack.count else { return nil }
        outer: for start in 0...(haystack.count - pattern.count) {
            for index in 0..<pattern.count where haystack[start + index] != pattern[index] {
                continue outer
            }
            return start
        }
        return nil
    }

    /// Whether `needle` occurs as a sequence of UTF-16 code units, like `includes`.
    func utf16Contains(_ needle: String) -> Bool {
        utf16Offset(of: needle) != nil
    }

    /// Code-unit equality, JavaScript's `===` on strings (no Unicode normalization).
    func utf16Equals(_ other: String) -> Bool {
        utf16.elementsEqual(other.utf16)
    }

    /// The substring between two UTF-16 offsets, like `slice(start, end)`.
    func utf16Slice(from start: Int, to end: Int? = nil) -> String {
        let length = utf16.count
        let lower = Swift.max(0, Swift.min(start, length))
        let upper = Swift.max(lower, Swift.min(end ?? length, length))
        let from = utf16.index(utf16.startIndex, offsetBy: lower)
        let to = utf16.index(utf16.startIndex, offsetBy: upper)
        return String(utf16[from..<to]) ?? String(decoding: Array(utf16[from..<to]), as: UTF16.self)
    }

    /// The pieces between line feeds, like `split("\n")`: a carriage return stays with its piece, since
    /// Swift would otherwise treat `\r\n` as one character and not split it.
    var javaScriptLines: [String] {
        unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { String(String.UnicodeScalarView($0)) }
    }

    /// Whether the string matches `^[A-Za-z_][A-Za-z0-9_]*$`, the identifier rule for variables.
    var isIdentifier: Bool {
        guard let first = unicodeScalars.first else { return false }
        guard first == "_" || first.isASCIILetter else { return false }
        return unicodeScalars.dropFirst().allSatisfy { $0 == "_" || $0.isASCIILetter || $0.isASCIIDigit }
    }
}
