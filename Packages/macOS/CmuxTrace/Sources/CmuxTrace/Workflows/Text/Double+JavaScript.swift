extension Double {
    /// The number JavaScript's `Number(text)` produces, NaN when the text is not numeric.
    ///
    /// Blank text is 0; surrounding white space is ignored; `0x`, `0o` and `0b` prefixes are read
    /// without a sign; `Infinity` may carry a sign; decimal literals accept `.5`, `5.` and exponents.
    /// Anything else (underscores, trailing garbage, `1,5`) is NaN. `Double(_:)` alone would accept
    /// `nan`, `inf` and hexadecimal floats, which JavaScript rejects.
    init(javaScript text: String) {
        let trimmed = text.javaScriptTrimmed
        guard !trimmed.isEmpty else {
            self = 0
            return
        }
        let bytes = Array(trimmed.utf8)
        if bytes.count > 2, bytes[0] == UInt8(ascii: "0") {
            let radix: Int?
            switch bytes[1] {
            case UInt8(ascii: "x"), UInt8(ascii: "X"): radix = 16
            case UInt8(ascii: "o"), UInt8(ascii: "O"): radix = 8
            case UInt8(ascii: "b"), UInt8(ascii: "B"): radix = 2
            default: radix = nil
            }
            if let radix {
                self = Double.integer(bytes.dropFirst(2), radix: radix)
                return
            }
        }
        switch trimmed {
        case "Infinity", "+Infinity": self = .infinity
        case "-Infinity": self = -.infinity
        default: self = Double.decimalLiteral(bytes)
        }
    }

    /// The integer JavaScript's `Math.round` gives: the nearest integer, halves rounded toward +∞.
    var javaScriptRounded: Double {
        guard isFinite else { return self }
        let floored = rounded(.down)
        return self - floored >= 0.5 ? floored + 1 : floored
    }

    /// Whether the value is an integer JavaScript represents exactly, like `Number.isSafeInteger`.
    var isSafeInteger: Bool {
        isFinite && self == rounded(.towardZero) && Swift.abs(self) <= 9_007_199_254_740_991
    }

    /// Whether the value is an integer, like `Number.isInteger`.
    var isJavaScriptInteger: Bool {
        isFinite && self == rounded(.towardZero)
    }

    /// Value of unsigned digits in `radix`, NaN when a digit is out of range.
    private static func integer(_ digits: ArraySlice<UInt8>, radix: Int) -> Double {
        var value = 0.0
        for byte in digits {
            let digit: Int
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): digit = Int(byte - UInt8(ascii: "0"))
            case UInt8(ascii: "a")...UInt8(ascii: "z"): digit = Int(byte - UInt8(ascii: "a")) + 10
            case UInt8(ascii: "A")...UInt8(ascii: "Z"): digit = Int(byte - UInt8(ascii: "A")) + 10
            default: return .nan
            }
            guard digit < radix else { return .nan }
            value = value * Double(radix) + Double(digit)
        }
        return value
    }

    /// Value of `[+-]? (digits [. digits?] | . digits) ([eE] [+-]? digits)?`, NaN otherwise.
    private static func decimalLiteral(_ bytes: [UInt8]) -> Double {
        var index = 0
        if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") { index += 1 }
        let integerStart = index
        while index < bytes.count, bytes[index].isASCIIDigitByte { index += 1 }
        var digitCount = index - integerStart
        if index < bytes.count, bytes[index] == UInt8(ascii: ".") {
            index += 1
            let fractionStart = index
            while index < bytes.count, bytes[index].isASCIIDigitByte { index += 1 }
            digitCount += index - fractionStart
        }
        guard digitCount > 0 else { return .nan }
        if index < bytes.count, bytes[index] == UInt8(ascii: "e") || bytes[index] == UInt8(ascii: "E") {
            index += 1
            if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") { index += 1 }
            let exponentStart = index
            while index < bytes.count, bytes[index].isASCIIDigitByte { index += 1 }
            guard index > exponentStart else { return .nan }
        }
        guard index == bytes.count else { return .nan }
        return Double(String(decoding: bytes, as: UTF8.self)) ?? .nan
    }
}

private extension UInt8 {
    var isASCIIDigitByte: Bool { self >= UInt8(ascii: "0") && self <= UInt8(ascii: "9") }
}
