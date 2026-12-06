import Foundation

/// The newest events of a session timeline, oldest first, within a fixed count.
///
/// A ring buffer: once full, each new event replaces the oldest one, which is only counted. An event's
/// id is its position among all the events appended, so ids stay stable when older events are dropped.
struct SessionEventLog {
    /// Most events kept.
    let capacity: Int
    /// Events dropped to stay within ``capacity``; also the id of the oldest event kept.
    private(set) var dropped = 0
    private var ring: [SessionDetailEvent] = []
    /// Index of the oldest event in ``ring`` once it is full.
    private var oldest = 0

    /// Creates an empty log.
    /// - Parameter capacity: Most events kept; must be positive.
    init(capacity: Int) {
        self.capacity = capacity
    }

    /// Kept events, oldest first.
    var events: [SessionDetailEvent] {
        Array(ring[oldest...] + ring[..<oldest])
    }

    /// Appends an event, dropping the oldest one when full.
    /// - Returns: The event's id.
    mutating func append(_ kind: SessionDetailEvent.Kind, tool: String?, summary: String, at date: Date?) -> Int {
        let id = dropped + ring.count
        let event = SessionDetailEvent(id: id, date: date, kind: kind, tool: tool, summary: summary, failed: false)
        if ring.count < capacity {
            ring.append(event)
        } else {
            ring[oldest] = event
            oldest = (oldest + 1) % capacity
            dropped += 1
        }
        return id
    }

    /// Marks an event failed; does nothing when it was already dropped.
    mutating func markFailed(_ id: Int) {
        guard id >= dropped, id < dropped + ring.count else { return }
        let index = (oldest + id - dropped) % ring.count
        let event = ring[index]
        ring[index] = SessionDetailEvent(
            id: event.id,
            date: event.date,
            kind: event.kind,
            tool: event.tool,
            summary: event.summary,
            failed: true
        )
    }
}
