extension Unicode.Scalar {
    /// Whether JavaScript's `String.prototype.trim` and `\s` treat the scalar as white space:
    /// the Zs category, tab, vertical tab, form feed, BOM and the four line terminators.
    var isJavaScriptWhitespace: Bool {
        switch value {
        case 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF:
            return true
        default:
            return false
        }
    }

    /// Whether a JavaScript regular expression's `.` refuses the scalar (a line terminator).
    var isJavaScriptLineTerminator: Bool {
        value == 0x0A || value == 0x0D || value == 0x2028 || value == 0x2029
    }

    /// Whether the scalar is an ASCII letter.
    var isASCIILetter: Bool {
        (value >= 0x41 && value <= 0x5A) || (value >= 0x61 && value <= 0x7A)
    }

    /// Whether the scalar is an ASCII digit.
    var isASCIIDigit: Bool {
        value >= 0x30 && value <= 0x39
    }
}
