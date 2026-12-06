import Foundation

/// The history list's filters: search text, date range, provider, folder and pinned-only.
public struct HistoryFilter: Sendable, Hashable, Codable {
    /// Words that must all appear in a session's title, prompt, folder, branch, model or id.
    public var searchText: String
    /// How far back the list reaches.
    public var dateRange: HistoryDateRange
    /// Only sessions of this provider, or all when nil.
    public var provider: SessionProvider?
    /// Only sessions that ran in exactly this folder, or all when nil.
    public var folder: String?
    /// Only pinned sessions, whatever their date.
    public var pinnedOnly: Bool

    /// Creates a filter; the defaults show everything.
    public init(
        searchText: String = "",
        dateRange: HistoryDateRange = .anyTime,
        provider: SessionProvider? = nil,
        folder: String? = nil,
        pinnedOnly: Bool = false
    ) {
        self.searchText = searchText
        self.dateRange = dateRange
        self.provider = provider
        self.folder = folder
        self.pinnedOnly = pinnedOnly
    }

    /// Whether any filter narrows the list.
    public var isActive: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || dateRange != .anyTime || provider != nil || folder != nil || pinnedOnly
    }
}
