import CmuxTrace

/// Which timeline events are shown: a kind, and optionally one tool.
struct SessionTimelineFilter: Equatable {
    /// Event kinds offered by the filter menu.
    enum Kind: Hashable, CaseIterable {
        case all, prompts, toolCalls, failures
    }

    var kind: Kind = .all
    /// Only this tool's calls, nil for every tool.
    var tool: String?

    /// Whether `event` passes the filter and matches `search` (case-insensitive, empty matches all).
    func shows(_ event: SessionDetailEvent, search: String) -> Bool {
        if let tool, event.tool != tool { return false }
        switch kind {
        case .all: break
        case .prompts: guard event.kind == .prompt else { return false }
        case .toolCalls: guard event.kind == .toolCall else { return false }
        case .failures: guard event.failed else { return false }
        }
        guard !search.isEmpty else { return true }
        return event.summary.localizedCaseInsensitiveContains(search) || (event.tool?.localizedCaseInsensitiveContains(search) ?? false)
    }
}
