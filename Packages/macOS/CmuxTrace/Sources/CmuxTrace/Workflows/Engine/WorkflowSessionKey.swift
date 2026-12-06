/// Names one live session of the active run: the key it is tracked, released and revealed by.
struct WorkflowSessionKey: Hashable, Sendable {
    /// The top-level block the session serves.
    let blockID: String
    /// Which of the block's sessions it is.
    let slot: WorkflowSessionSlot

    /// Whether the session serves one item of a pool block.
    var isPoolItem: Bool {
        if case .poolItem = slot { return true }
        return false
    }
}
