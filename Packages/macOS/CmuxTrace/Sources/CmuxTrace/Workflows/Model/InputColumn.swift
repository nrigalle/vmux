/// One column of an ``InputBlock`` table.
public struct InputColumn: Sendable, Hashable {
    /// How the cell is edited and checked.
    public enum Kind: String, Sendable, Hashable, CaseIterable {
        case text
        case url
        /// A value from ``InputColumn/options``.
        case `enum`
    }

    /// Key of the cell in each row's JSON object; an identifier.
    public var key: String
    /// Column header.
    public var label: String
    /// Cell kind.
    public var kind: Kind
    /// Allowed values of an ``Kind/enum`` column.
    public var options: [String]
    /// Whether a blank cell is refused.
    public var isRequired: Bool
    /// Hint under the header, or nil.
    public var help: String?

    /// Creates a column.
    /// - Parameters:
    ///   - key: Cell key.
    ///   - label: Header.
    ///   - kind: Cell kind.
    ///   - options: Allowed values for an enum column.
    ///   - isRequired: Whether blank cells are refused.
    ///   - help: Hint.
    public init(key: String, label: String, kind: Kind, options: [String] = [], isRequired: Bool = false, help: String? = nil) {
        self.key = key
        self.label = label
        self.kind = kind
        self.options = options
        self.isRequired = isRequired
        self.help = help
    }
}
