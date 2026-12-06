public import Foundation

/// Applies a ``HistoryFilter`` to the indexed sessions and resolves each row's title and pin.
public struct HistoryQuery: Sendable {
    /// The filters to apply.
    public let filter: HistoryFilter

    /// Creates a query.
    public init(filter: HistoryFilter) {
        self.filter = filter
    }

    /// Rows of the sessions passing every filter, in the input order (newest activity first).
    /// - Parameters:
    ///   - sessions: Indexed sessions, newest first.
    ///   - names: Names given in the app.
    ///   - pins: Pinned sessions.
    ///   - now: The current time, for the date range.
    ///   - calendar: Calendar and time zone of "today".
    public func rows(
        from sessions: [SessionSummary],
        names: [SessionID: String],
        pins: Set<SessionID>,
        now: Date,
        calendar: Calendar
    ) -> [HistoryRow] {
        let earliest = filter.pinnedOnly ? nil : filter.dateRange.earliestActivity(now: now, calendar: calendar)
        let terms = filter.searchText.split(whereSeparator: \.isWhitespace).map(String.init)
        var rows: [HistoryRow] = []
        for session in sessions {
            let isPinned = pins.contains(session.id)
            if filter.pinnedOnly, !isPinned { continue }
            if let earliest, session.lastActivityAt < earliest { continue }
            if let provider = filter.provider, session.id.provider != provider { continue }
            if let folder = filter.folder, session.cwd != folder { continue }
            let customName = names[session.id]
            let title = customName ?? session.automaticTitle ?? session.firstPrompt
            if !terms.isEmpty, !matches(terms, session: session, title: title) { continue }
            rows.append(HistoryRow(
                id: session.id,
                title: title,
                hasCustomName: customName != nil,
                lastActivityAt: session.lastActivityAt,
                cwd: session.cwd,
                folderName: session.cwd.map { ($0 as NSString).lastPathComponent },
                model: session.model,
                cost: session.usage.cost,
                tokens: session.usage.tokens.total,
                toolCalls: session.toolCalls,
                duration: session.startedAt.map { max(0, session.lastActivityAt.timeIntervalSince($0)) },
                isPinned: isPinned
            ))
        }
        return rows
    }

    /// Distinct folders of `sessions`, most recently used first, labelled by their last path
    /// component or by the last two when two folders share a name.
    public func folders(from sessions: [SessionSummary]) -> [HistoryFolder] {
        var paths: [String] = []
        var seen = Set<String>()
        for session in sessions {
            guard let cwd = session.cwd, seen.insert(cwd).inserted else { continue }
            paths.append(cwd)
        }
        var nameCounts: [String: Int] = [:]
        for path in paths {
            nameCounts[(path as NSString).lastPathComponent, default: 0] += 1
        }
        return paths.map { path in
            let name = (path as NSString).lastPathComponent
            guard nameCounts[name, default: 0] > 1 else { return HistoryFolder(path: path, label: name) }
            let parent = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
            return HistoryFolder(path: path, label: parent.isEmpty ? name : "\(parent)/\(name)")
        }
    }

    /// Whether every term appears, ignoring case and diacritics, in one of the session's texts.
    private func matches(_ terms: [String], session: SessionSummary, title: String?) -> Bool {
        let haystacks = [title, session.firstPrompt, session.cwd, session.gitBranch, session.model, session.id.nativeID]
            .compactMap { $0 }
        return terms.allSatisfy { term in
            haystacks.contains { $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }
}
