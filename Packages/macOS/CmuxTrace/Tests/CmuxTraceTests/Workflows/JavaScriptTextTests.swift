import Testing
@testable import CmuxTrace

@Suite("JavaScript text semantics")
struct JavaScriptTextTests {
    @Test func trimRemovesJavaScriptWhitespaceIncludingBOMAndLineSeparators() {
        #expect("\u{FEFF}\u{00A0} hi \u{2028}\t".javaScriptTrimmed == "hi")
        #expect(" \n ".isJavaScriptBlank)
        #expect(!"\u{200B}".isJavaScriptBlank)
    }

    @Test(arguments: [
        ("", 0.0), ("  12 ", 12), ("0x10", 16), ("0b101", 5), ("0o17", 15), ("1e3", 1000), (".5", 0.5), ("5.", 5),
        ("-3.25", -3.25), ("+7", 7), ("Infinity", .infinity), ("-Infinity", -.infinity),
    ])
    func numberConversionMatchesJavaScript(text: String, expected: Double) {
        #expect(Double(javaScript: text) == expected)
    }

    @Test(arguments: ["abc", "1_000", "1,5", "-0x10", "0x", "1e", "nan", "inf", "12px", "0x1p3", "."])
    func nonNumericTextIsNaN(text: String) {
        #expect(Double(javaScript: text).isNaN)
    }

    @Test(arguments: [(2.5, 3.0), (-2.5, -2.0), (0.49999999999999994, 0.0), (-0.5, 0.0), (1.4, 1.0), (1e300, 1e300)])
    func roundingMatchesMathRound(value: Double, expected: Double) {
        #expect(value.javaScriptRounded == expected)
    }

    @Test func utf16HelpersNeverSplitSurrogatePairs() {
        let text = "a😀b"
        #expect(text.utf16Length == 4)
        #expect(text.utf16Prefix(2) == "a")
        #expect(text.utf16Prefix(3) == "a😀")
        #expect(text.utf16Suffix(2) == "b")
        #expect(text.utf16Suffix(3) == "😀b")
        #expect("x == y".utf16Offset(of: " == ") == 1)
        #expect(!"é".utf16Equals("e\u{301}"))
    }

    @Test func linesSplitOnLineFeedOnly() {
        #expect("a\r\nb\n\nc".javaScriptLines == ["a\r", "b", "", "c"])
    }

    @Test(arguments: [("foo", true), ("_x9", true), ("1abc", false), ("a-b", false), ("a b", false), ("", false), ("é", false)])
    func identifiers(name: String, valid: Bool) {
        #expect(name.isIdentifier == valid)
    }
}
