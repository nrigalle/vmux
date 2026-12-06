/// Formats a double exactly as JavaScript's `Number.prototype.toString()` does.
///
/// Uses the shortest digit string that round-trips (Swift's `description` digits), then applies the
/// ECMAScript layout rules: plain digits up to 21 integer digits, `0.000001`-style fractions down to
/// six leading zeros, exponent notation (`1e+21`, `1.5e-7`) beyond.
public struct JavaScriptNumberFormatter: Sendable {
    /// Creates a formatter.
    public init() {}

    /// The JavaScript string of `value`; non-finite values give `NaN`, `Infinity` or `-Infinity`.
    public func string(from value: Double) -> String {
        if value.isNaN { return "NaN" }
        if value.isInfinite { return value < 0 ? "-Infinity" : "Infinity" }
        if value == 0 { return "0" }
        let sign = value < 0 ? "-" : ""
        let (digits, pointPosition) = shortestDigits(of: Swift.abs(value))
        return sign + layout(digits: digits, pointPosition: pointPosition)
    }

    /// Shortest round-trip digits (no leading or trailing zeros) and `n` such that the value is
    /// `0.d1d2… × 10^n`.
    private func shortestDigits(of value: Double) -> (digits: [Character], pointPosition: Int) {
        let text = value.description
        var mantissa = Substring(text)
        var exponent = 0
        if let marker = text.firstIndex(where: { $0 == "e" || $0 == "E" }) {
            mantissa = text[..<marker]
            exponent = Int(text[text.index(after: marker)...]) ?? 0
        }
        var digits: [Character] = []
        var integerDigits = 0
        var seenPoint = false
        for character in mantissa {
            if character == "." {
                seenPoint = true
            } else {
                digits.append(character)
                if !seenPoint { integerDigits += 1 }
            }
        }
        var pointPosition = integerDigits + exponent
        while digits.first == "0" {
            digits.removeFirst()
            pointPosition -= 1
        }
        while digits.last == "0" {
            digits.removeLast()
        }
        return (digits, pointPosition)
    }

    private func layout(digits: [Character], pointPosition n: Int) -> String {
        let k = digits.count
        if k <= n && n <= 21 {
            return String(digits) + String(repeating: "0", count: n - k)
        }
        if n > 0 && n <= 21 {
            return String(digits[..<n]) + "." + String(digits[n...])
        }
        if n > -6 && n <= 0 {
            return "0." + String(repeating: "0", count: -n) + String(digits)
        }
        let exponent = n - 1
        let exponentText = (exponent < 0 ? "-" : "+") + String(Swift.abs(exponent))
        if k == 1 {
            return String(digits) + "e" + exponentText
        }
        return String(digits[0]) + "." + String(digits[1...]) + "e" + exponentText
    }
}
