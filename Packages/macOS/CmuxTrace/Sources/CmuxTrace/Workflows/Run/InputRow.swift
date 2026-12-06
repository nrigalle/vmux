/// One submitted row of an input table, cells in column order.
public struct InputRow: Sendable, Hashable {
    /// One cell.
    public struct Cell: Sendable, Hashable {
        /// Column key.
        public let key: String
        /// Cell text, empty when left blank.
        public let value: String

        /// Creates a cell.
        public init(key: String, value: String) {
            self.key = key
            self.value = value
        }
    }

    /// Cells in column order.
    public let cells: [Cell]

    /// Creates a row.
    public init(cells: [Cell]) {
        self.cells = cells
    }

    /// The row as one compact JSON object, the line map and pool blocks read as one item.
    public var jsonLine: String {
        var object = JSONObject()
        for cell in cells {
            object[cell.key] = .string(cell.value)
        }
        return JSONWriter().string(from: .object(object))
    }
}
