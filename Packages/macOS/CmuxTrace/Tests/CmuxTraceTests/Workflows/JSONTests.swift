import Foundation
import Testing
@testable import CmuxTrace

@Suite("JSON")
struct JSONTests {
    private let parser = JSONParser()
    private let writer = JSONWriter()

    @Test func objectsKeepKeyOrderAndDuplicatesKeepTheirFirstPosition() throws {
        let value = try parser.parse(#"{"b":1,"a":2,"b":3}"#)
        let object = try #require(value.objectValue)
        #expect(object.keys == ["b", "a"])
        #expect(object["b"] == .number(3))
        #expect(writer.string(from: value) == #"{"b":3,"a":2}"#)
    }

    @Test func indentedOutputMatchesStringifyWithTwoSpaces() throws {
        let value = try parser.parse(#"{"a":[1,{"b":null}],"c":{},"d":[]}"#)
        #expect(writer.string(from: value, style: .indented(2)) == """
        {
          "a": [
            1,
            {
              "b": null
            }
          ],
          "c": {},
          "d": []
        }
        """)
    }

    @Test(arguments: [
        (0.0, "0"), (-0.0, "0"), (1.0, "1"), (1.5, "1.5"), (100.0, "100"), (0.001, "0.001"),
        (1e-7, "1e-7"), (1.5e-7, "1.5e-7"), (123456789012345680000.0, "123456789012345680000"),
        (1e21, "1e+21"), (1.5e22, "1.5e+22"), (0.1, "0.1"), (1790000000000.0, "1790000000000"),
        (-2500.25, "-2500.25"), (5e-324, "5e-324"), (0.000001, "0.000001"),
    ])
    func numbersFormatLikeJavaScript(value: Double, expected: String) {
        #expect(JavaScriptNumberFormatter().string(from: value) == expected)
    }

    @Test func stringsEscapeOnlyWhatStringifyEscapes() throws {
        let text = "quote\" backslash\\ slash/ tab\t newline\n bell\u{07} é 😀 \u{2028}"
        let encoded = writer.string(from: .string(text))
        #expect(encoded == "\"quote\\\" backslash\\\\ slash/ tab\\t newline\\n bell\\u0007 é 😀 \u{2028}\"")
        #expect(try parser.parse(encoded) == .string(text))
    }

    @Test func escapesAndSurrogatesDecode() throws {
        #expect(try parser.parse(#""\ud83d\ude00 \u00e9 \/""#) == .string("\u{1F600} \u{E9} /"))
        #expect(try parser.parse(#""\ud83d""#) == .string("\u{FFFD}"))
    }

    @Test(arguments: ["", "{", "[1,]", "{\"a\" 1}", "01", "1.", ".5", "tru", "\"\u{01}\"", "[] []", "{\"a\":1,}", "NaN"])
    func invalidTextIsRejected(text: String) {
        #expect(throws: JSONParser.SyntaxError.self) { try parser.parse(text) }
    }

    @Test func deepNestingIsRejectedInsteadOfOverflowing() {
        let text = String(repeating: "[", count: 100_000) + String(repeating: "]", count: 100_000)
        #expect(throws: JSONParser.SyntaxError.self) { try parser.parse(text) }
    }

    @Test func numbersFollowTheJSONGrammar() throws {
        #expect(try parser.parse("-0.5e2") == .number(-50))
        #expect(try parser.parse("1e400").numberValue == nil)
    }
}
