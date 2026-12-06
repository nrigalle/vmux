/// A folder offered by the history list's folder filter.
public struct HistoryFolder: Identifiable, Sendable, Hashable {
    /// Full path, matched exactly against a session's folder.
    public let path: String
    /// Short label: the last path component, or the last two when that alone is ambiguous.
    public let label: String

    public var id: String { path }
}
