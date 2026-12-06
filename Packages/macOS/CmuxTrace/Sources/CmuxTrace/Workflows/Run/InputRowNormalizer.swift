/// Checks a submitted table against its input block and keeps only the defined columns.
///
/// Every defined column is read in order: an absent cell becomes empty text, a cell of another type is
/// refused, a required cell must not be blank, an enum cell must use one of its options (or be empty).
/// Extra keys are dropped. The first problem is reported with its row number, counted from 1.
public struct InputRowNormalizer: Sendable {
    /// Why a submission was refused, with the sentence shown to the user.
    public struct Rejection: Error, Sendable, Hashable {
        /// Sentence shown to the user.
        public let message: String
    }

    /// Creates a normalizer.
    public init() {}

    /// The rows kept for `block`, or the first problem found.
    /// - Parameters:
    ///   - rows: Submitted rows, each expected to be a JSON object of strings.
    ///   - block: The input block being answered.
    public func normalize(_ rows: [JSONValue], for block: InputBlock) -> Result<[InputRow], Rejection> {
        guard !rows.isEmpty else { return .failure(Rejection(message: "Add at least one row before continuing.")) }
        guard rows.count <= InputBlock.maxRows else { return .failure(Rejection(message: "Input tables are limited to 500 rows per run.")) }
        var normalized: [InputRow] = []
        for (index, raw) in rows.enumerated() {
            let number = index + 1
            guard let record = raw.objectValue else {
                return .failure(Rejection(message: "Row \(number) is not a valid input row."))
            }
            var cells: [InputRow.Cell] = []
            for column in block.columns {
                let rawCell = record[column.key]
                if let rawCell, rawCell.stringValue == nil {
                    return .failure(Rejection(message: "Row \(number), \"\(column.label)\" must be text."))
                }
                let value = rawCell?.stringValue ?? ""
                if column.isRequired, value.isJavaScriptBlank {
                    return .failure(Rejection(message: "Row \(number), \"\(column.label)\" is required."))
                }
                if column.kind == .enum, !value.isEmpty, !column.options.contains(where: { $0.utf16Equals(value) }) {
                    return .failure(Rejection(message: "Row \(number), \"\(column.label)\" must use one of its configured options."))
                }
                cells.append(InputRow.Cell(key: column.key, value: value))
            }
            normalized.append(InputRow(cells: cells))
        }
        return .success(normalized)
    }

    /// Normalizes rows typed as string dictionaries, the shape the table editor produces.
    public func normalize(_ rows: [[String: String]], for block: InputBlock) -> Result<[InputRow], Rejection> {
        normalize(rows.map { row in .object(JSONObject(row.map { ($0.key, JSONValue.string($0.value)) })) }, for: block)
    }
}
