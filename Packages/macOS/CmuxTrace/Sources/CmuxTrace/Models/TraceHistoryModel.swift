public import Foundation
public import Observation

/// One window's history list: its filters and the rows they select.
///
/// Rows are recomputed when the filter changes and whenever the sessions, pins, names or the current
/// day change, so views read plain values and never filter in `body`.
@MainActor
@Observable
public final class TraceHistoryModel {
    /// Active filters.
    public var filter = HistoryFilter() {
        didSet { if filter != oldValue { recompute() } }
    }
    /// Rows passing the filters, newest activity first.
    public private(set) var rows: [HistoryRow] = []
    /// Folders offered by the folder filter.
    public private(set) var folders: [HistoryFolder] = []
    /// Sessions indexed, before filtering.
    public private(set) var totalCount = 0

    @ObservationIgnored private let sessions: TraceSessionsModel
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let now: @Sendable () -> Date

    /// Creates a history list over the app's sessions.
    /// - Parameters:
    ///   - sessions: The app-wide sessions model.
    ///   - calendar: Calendar and time zone of the date filters.
    ///   - now: Clock, injectable for tests.
    public init(sessions: TraceSessionsModel, calendar: Calendar, now: @escaping @Sendable () -> Date = { Date() }) {
        self.sessions = sessions
        self.calendar = calendar
        self.now = now
        track()
    }

    /// Clears every filter.
    public func clearFilters() {
        filter = HistoryFilter()
    }

    /// Recomputes now and again after the next change of any input read while computing.
    private func track() {
        withObservationTracking {
            recompute()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.track() }
        }
    }

    private func recompute() {
        let all = sessions.snapshot.sessions
        let query = HistoryQuery(filter: filter)
        _ = sessions.today
        let newRows = query.rows(from: all, names: sessions.names, pins: sessions.pins, now: now(), calendar: calendar)
        let newFolders = query.folders(from: all)
        if newRows != rows { rows = newRows }
        if newFolders != folders { folders = newFolders }
        if totalCount != all.count { totalCount = all.count }
        if let folder = filter.folder, !newFolders.contains(where: { $0.path == folder }) {
            filter.folder = nil
        }
    }
}
