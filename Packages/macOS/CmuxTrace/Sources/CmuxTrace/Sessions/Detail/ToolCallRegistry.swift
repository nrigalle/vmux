/// The latest tool calls of one transcript by id, so a result read lines later can settle its call.
///
/// Keeps the newest ``capacity`` calls: a result follows its call within a few lines, so older calls are
/// forgotten rather than kept for the whole transcript.
struct ToolCallRegistry {
    /// A file edit a Claude call made, as counted before its result, which may record the exact change.
    struct PendingEdit {
        /// The edited file.
        let path: String
        /// Lines counted as added from the call's own texts.
        let added: Int
        /// Lines counted as removed from the call's own texts.
        let removed: Int
    }

    /// What a result needs to know about its call.
    struct Call {
        /// Tool name, for the per-tool failure count.
        let tool: String
        /// The call's timeline event, nil when it is not on the timeline.
        let eventID: Int?
        /// The call's edit in the file history being read, nil when it did not edit that file.
        let historyEntry: Int?
        /// The edit to revise when the result records the exact change; cleared once the result is read.
        var pendingEdit: PendingEdit?
        /// Whether a result already marked the call failed.
        var failed = false
    }

    /// Most calls remembered.
    let capacity: Int
    private var calls: [String: Call] = [:]
    /// Remembered ids as a ring; once full, the oldest id sits at ``next``.
    private var order: [String] = []
    private var next = 0

    /// Creates an empty registry.
    /// - Parameter capacity: Most calls remembered; must be positive.
    init(capacity: Int = 4_096) {
        self.capacity = capacity
    }

    /// Whether `id` names a remembered call.
    func contains(_ id: String) -> Bool {
        calls[id] != nil
    }

    /// The remembered call named `id`.
    func call(_ id: String) -> Call? {
        calls[id]
    }

    /// Remembers a call, forgetting the oldest one when full; an id seen before takes the new call.
    mutating func register(_ id: String, tool: String, eventID: Int?, historyEntry: Int? = nil, pendingEdit: PendingEdit? = nil) {
        if calls[id] == nil {
            if order.count < capacity {
                order.append(id)
            } else {
                calls[order[next]] = nil
                order[next] = id
                next = (next + 1) % capacity
            }
        }
        calls[id] = Call(tool: tool, eventID: eventID, historyEntry: historyEntry, pendingEdit: pendingEdit)
    }

    /// Marks a call failed.
    /// - Returns: The call the first time it fails, nil when it is unknown or already failed.
    mutating func markFailed(_ id: String) -> Call? {
        guard var call = calls[id], !call.failed else { return nil }
        call.failed = true
        calls[id] = call
        return call
    }

    /// Hands over the edit a call made for revision, once: a second result of the call finds none.
    mutating func takePendingEdit(_ id: String) -> PendingEdit? {
        guard let edit = calls[id]?.pendingEdit else { return nil }
        calls[id]?.pendingEdit = nil
        return edit
    }
}
