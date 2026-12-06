import CmuxTrace

/// Everything a history row draws: title, provider and folder (or live state), then time,
/// duration and cost in fixed columns.
struct HistoryRowValue: Identifiable, Equatable, Sendable {
    /// What an agent still running the session is doing, nil once nothing runs it.
    enum Live: Equatable, Sendable {
        case running, needsYou
    }

    let id: SessionID
    let title: String
    let provider: SessionProvider
    /// Folder name, or the no-folder label.
    let folder: String
    /// Full folder path, for the tooltip.
    let folderPath: String?
    let live: Live?
    /// Last activity, as a time of day (the day is its group's header).
    let time: String
    /// Duration, empty when unknown.
    let duration: String
    /// API-equivalent cost.
    let cost: String
    let isPinned: Bool
}
