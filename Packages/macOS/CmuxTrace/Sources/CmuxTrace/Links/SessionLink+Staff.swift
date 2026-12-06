public import Foundation

/// The team's staff as it changes after it started: a member that is let go, and the levels
/// the person gives. Hiring has its own file, ``SessionLink/scheduleHire(_:by:requestID:limit:installedModels:now:rule:)``.
extension SessionLink {
    /// Why a message that waited for a member reads as cancelled once that member left.
    public static func notSentReason(for name: String) -> String {
        "Not sent · \(name) left"
    }

    /// Removes a member from the team for good: your user's act alone (agents let members go,
    /// see ``letGo(_:by:why:checkpoint:now:)``). In this order: it loses its right to hire, and the
    /// hires it was starting fail; what waited for it is not sent (a message already typed, or that
    /// may have been, is kept as it is); the members that reported to it report to the one it
    /// reported to; a seat's go to the other seat, and another lead's to the CEO; a CEO or a CTO
    /// that leaves leaves its seat empty; the removal is written in the team's history. It stays in
    /// ``members``, so what it wrote keeps its name and its color.
    /// - Returns: The member as it left.
    /// - Throws: ``SessionLinkError/ended``; ``SessionLinkError/notLinked``;
    ///   ``SessionLinkError/alreadyLeft(_:)``; ``SessionLinkError/removedByOwnerOnly`` for an agent.
    @discardableResult
    public mutating func dismiss(_ panelID: UUID, by actor: SessionLinkActor, now: Date, makeID: () -> String) throws(SessionLinkError) -> SessionLinkMember {
        guard state != .ended else { throw .ended }
        guard let index = members.firstIndex(where: { $0.panelID == panelID }) else { throw .notLinked }
        let leaving = members[index]
        guard leaving.isCurrent else { throw .alreadyLeft(leaving.name) }
        guard case .owner = actor else { throw .removedByOwnerOnly }
        members[index].leftAt = now
        failHiresBeingStarted(by: panelID, reason: "\(leaving.name) \(Self.hirerLeftReason)", now: now)
        for waiting in log.indices where log[waiting].to == panelID && log[waiting].isPending {
            log[waiting].state = .cancelled(reason: Self.notSentReason(for: leaving.name))
        }
        if ceo == panelID { ceo = nil }
        if cto == panelID { cto = nil }
        record(.dismissed(member: panelID, by: nil), text: "\(leaving.name) was removed from the team", now: now, makeID: makeID)
        return members[index]
    }

}
