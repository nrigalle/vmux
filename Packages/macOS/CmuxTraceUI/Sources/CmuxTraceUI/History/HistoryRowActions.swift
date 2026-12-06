/// What a history row can do, bound to one session by the list.
struct HistoryRowActions {
    let resume: () -> Void
    /// Copies the conversation; true when something was copied.
    let copyChat: () async -> Bool
    let togglePin: () -> Void
    let revealTranscript: () -> Void
    let showDetails: () -> Void
}
