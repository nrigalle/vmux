public import Foundation

/// Everything the session dashboard shows, read from one transcript when the dashboard opens.
///
/// Bounded: the timeline keeps the newest ``SessionDetailReader/maxEvents`` events and each
/// event's text is cut to one short line, so a week-long session stays a few hundred kilobytes.
public struct SessionDetail: Sendable, Hashable {
    /// First recorded activity.
    public let startedAt: Date?
    /// Last recorded activity.
    public let endedAt: Date?
    /// Tool calls the agent made.
    public let toolCalls: Int
    /// Tool calls whose result was an error.
    public let failedToolCalls: Int
    /// Lines added by file edits.
    public let linesAdded: Int
    /// Lines removed by file edits.
    public let linesRemoved: Int
    /// Prompt tokens of each assistant response: the context in use over time.
    public let contextTimeline: [SessionDetailPoint]
    /// Cumulative API-equivalent cost in US dollars after each priced response.
    public let costTimeline: [SessionDetailPoint]
    /// Calls per tool, most used first.
    public let toolStats: [SessionToolStat]
    /// Prompts, tool calls and compactions in order, oldest first.
    public let events: [SessionDetailEvent]
    /// Older events left out to stay within the event limit.
    public let droppedEvents: Int
    /// Files the session edited, most changed first, memory files excluded.
    public let filesTouched: [SessionFileEdits]
    /// Memory files the session edited: `CLAUDE.md`, `AGENTS.md` and Claude's memory folder.
    public let memoryEdits: [SessionFileEdits]

    /// Creates a detail.
    public init(
        startedAt: Date?,
        endedAt: Date?,
        toolCalls: Int,
        failedToolCalls: Int,
        linesAdded: Int,
        linesRemoved: Int,
        contextTimeline: [SessionDetailPoint],
        costTimeline: [SessionDetailPoint],
        toolStats: [SessionToolStat],
        events: [SessionDetailEvent],
        droppedEvents: Int,
        filesTouched: [SessionFileEdits],
        memoryEdits: [SessionFileEdits]
    ) {
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.toolCalls = toolCalls
        self.failedToolCalls = failedToolCalls
        self.linesAdded = linesAdded
        self.linesRemoved = linesRemoved
        self.contextTimeline = contextTimeline
        self.costTimeline = costTimeline
        self.toolStats = toolStats
        self.events = events
        self.droppedEvents = droppedEvents
        self.filesTouched = filesTouched
        self.memoryEdits = memoryEdits
    }

    /// Time between the first and last recorded activity, nil when either is unknown.
    public var duration: TimeInterval? {
        guard let startedAt, let endedAt else { return nil }
        return max(0, endedAt.timeIntervalSince(startedAt))
    }
}
