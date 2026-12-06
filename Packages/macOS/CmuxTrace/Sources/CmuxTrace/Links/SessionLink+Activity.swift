public import Foundation

/// What the app sees of a member right now: whether a turn runs in
/// its terminal, as cmux's own running/idle state of that pane says, since when the app has seen
/// it so, and what cmux's hooks say holds it. One value read by the hub, the sidebar, the counts
/// and the "not moving" alert. The app only shows it; a provider error that ended a turn is not
/// part of it (the member reads stopped, its supervisor is told once, see `CmuxStartCheck`).
public struct SessionLinkMemberSight: Sendable, Equatable {
    /// Whether a turn runs.
    public enum Turn: Sendable, Equatable {
        case working, stopped
        /// No agent of the member's provider runs in its terminal, or the terminal is gone.
        case exited
    }

    /// What holds a stopped member for the person: a question or an approval open in its terminal.
    public enum PersonWait: String, Sendable, Equatable {
        case question, approval
    }

    public var turn: Turn
    /// Since when the app has seen this turn state; for an exited member, its last sign of life
    /// (`.distantPast` when none).
    public var since: Date
    /// What holds it for the person, nil for nothing.
    public var personWait: PersonWait?

    public init(turn: Turn, since: Date, personWait: PersonWait? = nil) {
        self.turn = turn
        self.since = since
        self.personWait = personWait
    }

    /// A turn running since `since`.
    public static func working(since: Date) -> SessionLinkMemberSight {
        SessionLinkMemberSight(turn: .working, since: since)
    }

    /// No turn running since `since`, whatever ended the last one.
    public static func stopped(since: Date, personWait: PersonWait? = nil) -> SessionLinkMemberSight {
        SessionLinkMemberSight(turn: .stopped, since: since, personWait: personWait)
    }

    /// No agent of the member runs in its terminal; `since` is its newest sign of life.
    public static func exited(since: Date) -> SessionLinkMemberSight {
        SessionLinkMemberSight(turn: .exited, since: since)
    }
}

/// A member's activity as the hub shows it: one value per member, from the same sight and roster.
public enum SessionLinkMemberActivity: Sendable, Equatable {
    /// A turn runs.
    case working(since: Date)
    /// No turn runs.
    case stopped(since: Date)
    /// The person holds it: a question or an approval in its terminal.
    case atQuestion(SessionLinkMemberSight.PersonWait)
    /// Its agent is not running in its terminal, or its terminal is gone; `lastSeen` is its
    /// newest sign of life, when known.
    case exited(lastSeen: Date?)
    /// The app has no sight of it (its team is paused, or no look ran yet); the evidence says why.
    case unknown(evidence: String)
    /// Let go, its conversation kept.
    case parked
    /// Being let go: its stop and its terminal's close are not confirmed yet.
    case lettingGo
    /// A let go or a bring back that failed, with its cause.
    case parkingFailed(reason: String?)
    /// No longer in the team, or the team ended.
    case retired
}

extension SessionLink {
    /// A member's activity from the app's sight of it: its departure or parking wins over any
    /// sight, so a parked, retiring or failed let go never reads as working.
    /// - Parameters:
    ///   - sight: What the app sees of it now; nil when it has no sight.
    ///   - evidence: Why there is no sight, for an unknown activity.
    public func memberActivity(of panelID: UUID, sight: SessionLinkMemberSight?, evidence: String? = nil) -> SessionLinkMemberActivity {
        guard state != .ended, let member = currentMember(inPanel: panelID) else { return .retired }
        switch member.parking?.phase {
        case .lettingGo?: return .lettingGo
        case .parked?: return .parked
        case .failed?: return .parkingFailed(reason: member.parking?.failure)
        case nil: break
        }
        guard let sight else {
            return .unknown(evidence: evidence ?? (isActive ? "Not looked at yet." : "The team is paused."))
        }
        switch sight.turn {
        case .working: return .working(since: sight.since)
        case .stopped:
            if let wait = sight.personWait { return .atQuestion(wait) }
            return .stopped(since: sight.since)
        case .exited: return .exited(lastSeen: sight.since == .distantPast ? nil : sight.since)
        }
    }

    /// Returns the worker role's reminder while its team and technical lead are active. It ends
    /// with the proof reminder, and vmux-worker carries the whole sentence word for word.
    public func stopReminder(for panelID: UUID) -> String? {
        guard isActive, let member = currentMember(inPanel: panelID), level(of: member) == .worker, member.parking == nil, seat(of: panelID) == nil,
              supervisor(of: panelID).flatMap({ currentMember(inPanel: $0) }) != nil else { return nil }
        return "When you stop, the app may remind you to send what your lead has not heard yet. If there is something, send it. If there is nothing new, just stop. " + SessionLinkPrompt.proofReminder
    }
}
