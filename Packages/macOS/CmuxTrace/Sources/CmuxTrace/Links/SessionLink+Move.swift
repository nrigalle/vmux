public import Foundation

/// A parked member coming back in a new pane (wave M, M4): the person closed the pane it was
/// let go in, so its conversation resumes in a pane the app opens, and the team follows it there.
extension SessionLink {
    /// Why a member is not moved to another pane.
    public static let moveRefusal = "Only a member that is let go or on its way back, or a missing seat resuming its own conversation, "
        + "moves to a new pane, and only to a pane no member holds."

    /// Moves a parked member (let go, on its way back, or failed) to the pane `newPanel`: the
    /// member, what it wrote and was sent, its drafts, the members and hires it supervises, its
    /// events and everyone's parking now name the new pane. Its conversation and its place in the
    /// team stay.
    ///
    /// A seat is never let go, but one whose pane is gone is brought back in a new pane by the
    /// hub (`.bringBackSeat`): it moves too, only with `resuming` naming its own conversation,
    /// and only when the caller found its agent not running (the model cannot see processes).
    /// - Parameter resuming: The conversation the new pane resumes; required for a seat.
    /// - Throws: ``SessionLinkError/refused(_:)`` with ``moveRefusal``.
    public mutating func moveMember(_ panelID: UUID, to newPanel: UUID, resuming: SessionID? = nil) throws(SessionLinkError) {
        guard state != .ended else { throw .ended }
        guard newPanel != panelID, !members.contains(where: { $0.panelID == newPanel }),
              let index = members.firstIndex(where: { $0.panelID == panelID && $0.isCurrent }) else {
            throw .refused(Self.moveRefusal)
        }
        if seat(of: panelID) != nil {
            guard let resuming, members[index].sessionID == resuming else { throw .refused(Self.moveRefusal) }
        } else {
            guard members[index].parking != nil || (resuming != nil && members[index].sessionID == resuming) else { throw .refused(Self.moveRefusal) }
        }
        let swap = { (id: UUID) -> UUID in id == panelID ? newPanel : id }
        for member in members.indices {
            members[member].panelID = swap(members[member].panelID)
            members[member].supervisor = members[member].supervisor.map(swap)
            let by = members[member].parking?.by
            members[member].parking?.by = by.map(swap)
        }
        log = log.map { $0.movingPanels(swap) }
        // The person's read marks follow the conversations the member is in: nothing it wrote
        // reads as unread again because it moved.
        let old = panelID.uuidString
        ownerRead = Dictionary(ownerRead.map { key, date in
            guard key.contains(old) else { return (key, date) }
            let agents = key.split(separator: "+").map { UUID(uuidString: String($0)).map(swap)?.uuidString ?? String($0) }
            return (agents.sorted().joined(separator: "+"), date)
        }, uniquingKeysWith: max)
        // History lines name the old pane: every pane that led to it leads to the new one.
        for (earlier, moved) in movedPanels where moved == panelID { movedPanels[earlier] = newPanel }
        movedPanels[panelID] = newPanel
        ceo = ceo.map(swap)
        cto = cto.map(swap)
        for hire in pendingHires.indices { pendingHires[hire].hirer = swap(pendingHires[hire].hirer) }
        for hire in putAwayHires.indices { putAwayHires[hire].hirer = swap(putAwayHires[hire].hirer) }
    }
}

extension SessionLinkMessage {
    /// The entry with every pane it names (sender, recipient, audience, event) passed through
    /// `swap`, which gives a moved pane's new one and any other unchanged.
    func movingPanels(_ swap: (UUID) -> UUID) -> SessionLinkMessage {
        var message = self
        message.from = from.map(swap)
        message.to = swap(to)
        message.audience = audience?.map(swap)
        switch event {
        case let .hired(member, by)?: message.event = .hired(member: swap(member), by: swap(by))
        case let .dismissed(member, by)?: message.event = .dismissed(member: swap(member), by: by.map(swap))
        case let .stepEnded(by)?: message.event = .stepEnded(by: swap(by))
        case nil: break
        }
        return message
    }
}
