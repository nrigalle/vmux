/// The fields of a tool call's input object that the dashboard reads: its string values by key.
///
/// Decoding is fast but loses key order, so the first string input, which summarizes a tool with no
/// named subject, is only known here when the input holds at most one string. Otherwise the caller
/// parses the line with ``JSONParser``, which keeps the order.
struct ToolInputFields: Decodable, Sendable {
    /// Any key of the input object.
    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }

        init(stringValue: String) {
            self.stringValue = stringValue
        }

        init?(intValue: Int) {
            nil
        }
    }

    /// String values by key; other values are left out.
    let strings: [String: String]

    /// An input without fields.
    init() {
        strings = [:]
    }

    init(from decoder: any Decoder) throws {
        let input = try decoder.container(keyedBy: Key.self)
        var strings: [String: String] = [:]
        for key in input.allKeys {
            if let value = try? input.decode(String.self, forKey: key) { strings[key.stringValue] = value }
        }
        self.strings = strings
    }

    /// The first string input when order does not matter: the only one, or none; nil when there are several.
    var onlyString: String? {
        strings.count <= 1 ? strings.values.first ?? "" : nil
    }
}
