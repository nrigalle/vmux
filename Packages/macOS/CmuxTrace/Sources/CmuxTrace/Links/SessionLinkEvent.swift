public import Foundation

/// Who asks for something in a team: one of its members, or the person who owns it.
public enum SessionLinkActor: Sendable, Hashable {
    /// The member in that terminal.
    case member(UUID)
    /// The person, from the hub or the Details page.
    case owner
}

/// Something that happened to the team, kept in its history for the hub alone: it is drawn
/// among the messages as a notice of the app with its time. It is never typed into a session,
/// never delivered, and never counted as unread.
public enum SessionLinkEvent: Sendable, Hashable, Codable {
    /// A member hired another, which joined the team.
    case hired(member: UUID, by: UUID)
    /// A member left the team; `by` is the member that dismissed it, nil for the person.
    case dismissed(member: UUID, by: UUID?)
    /// A seat ended the step under way: its leads and workers were let go (wave M).
    case stepEnded(by: UUID)
}

/// The team's history of what happened to it.
extension SessionLink {
    /// What happened to the team, oldest first: the entries of its history that carry an event.
    public var events: [SessionLinkMessage] {
        log.filter { $0.kind == .event }
    }
}
