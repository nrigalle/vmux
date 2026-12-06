/// Bytes of script output accepted so far across its output streams.
actor OutputBudget {
    let limit: Int
    private(set) var used = 0
    private(set) var overflowed = false

    init(limit: Int) {
        self.limit = limit
    }

    /// Accepts `count` more bytes; false once the limit is passed.
    func consume(_ count: Int) -> Bool {
        guard !overflowed else { return false }
        used += count
        if used > limit { overflowed = true }
        return !overflowed
    }
}
