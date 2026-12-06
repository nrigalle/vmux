import CmuxTrace

/// What the dashboard has read of its session's transcript.
enum SessionDashboardState {
    /// The first reading is in progress.
    case loading
    /// The latest reading.
    case loaded(SessionDetail)
    /// The transcript could not be read; the message says so.
    case failed(String)
}
