import CmuxTrace
import Foundation

// Where the hub reads and changes what hiring adds to a team: a member's color, whether it
// left, what it was hired with, the team's events, its hires that are still starting, what its
// hires may do, a member's level, an accepted report. Everything else in the hub works on the
// values made here (`HubMember`, `HubEvent`, `HubPendingHire`, `HubHirePermissions`) and on
// `SessionLink.currentMembers`, so a name that changes in the model changes this file only.

// MARK: Members

extension HubMember {
    /// Every member a team ever had, in the order they joined: each with the color it was given
    /// when it joined, whether it is still there, and what the app started it with when it was
    /// hired.
    static func all(in link: SessionLink) -> [HubMember] {
        link.members.map { member in
            HubMember(
                member: member,
                index: member.colorIndex,
                isCurrent: member.isCurrent,
                leftAt: member.leftAt,
                isHire: member.isHire,
                launchedModel: member.model,
                launchedEffort: member.effort
            )
        }
    }

    /// The members still in the team, in the order they joined.
    static func current(in link: SessionLink) -> [HubMember] {
        all(in: link).filter(\.isCurrent)
    }

    /// One member by its terminal, also one that left; nil for a terminal the team never held.
    static func of(_ panelID: UUID, in link: SessionLink) -> HubMember? {
        all(in: link).first { $0.id == panelID }
    }
}

extension SessionLink {
    /// Whether the member in a terminal left the team.
    func hasLeft(_ panelID: UUID) -> Bool {
        member(inPanel: panelID)?.isCurrent == false
    }
}

// MARK: Events

/// Something that happened to the team, which the hub says as a notice in its conversations:
/// a hire, a member leaving. Never a message: nothing of it is
/// typed, delivered or counted as unread.
struct HubEvent: Identifiable, Equatable {
    enum Kind: Equatable {
        case hired(member: UUID, by: UUID)
        /// `by` is nil when the person removed the member.
        case dismissed(member: UUID, by: UUID?)
        /// A seat ended the step: its leads and workers were let go.
        case stepEnded(by: UUID)
    }

    let id: String
    let at: Date
    let kind: Kind

    /// The events among some entries of a team's log, in their order.
    static func all(of entries: [SessionLinkMessage]) -> [HubEvent] {
        entries.compactMap { message in
            guard let event = message.event else { return nil }
            let kind: Kind
            switch event {
            case let .hired(member, by): kind = .hired(member: member, by: by)
            case let .dismissed(member, by): kind = .dismissed(member: member, by: by)
            case let .stepEnded(by): kind = .stepEnded(by: by)
            }
            return HubEvent(id: message.id, at: message.createdAt, kind: kind)
        }
    }
}

// MARK: Hires that are starting

/// A hire the team wrote down that is not a member yet: its terminal is being opened, or its
/// start failed. Shown on the Details page under the member that hires it, never as a member at
/// work, and counted nowhere among the members.
struct HubPendingHire: Identifiable, Equatable {
    enum State: Equatable {
        /// Written down or being started: both read as "Starting".
        case starting
        case failed(reason: String)
    }

    /// The request's id.
    let id: String
    let name: String
    let rank: SessionLinkRole
    let role: String
    let provider: SessionProvider
    /// What it is hired to run.
    let model: String
    let effort: String
    /// The member that hires it.
    let hirer: UUID
    let state: State
    /// The identity color the team keeps for it from the moment it is accepted: the one it
    /// will have as a member.
    var colorIndex = 0
    /// Why it is hired: the part of the plan a technical lead serves, the need a worker answers.

    /// Takes a hire whose start failed off a team: the person read it. One that is still
    /// starting stays: it is the app's to finish or to fail.
    static func clearFailed(_ requestID: String, in link: inout SessionLink) {
        link.forgetHire(requestID: requestID)
    }

    /// The team's hires that are not members yet, in the order they were asked for.
    static func all(in link: SessionLink) -> [HubPendingHire] {
        link.pendingHires.map { pending in
            let state: State
            switch pending.state {
            case .scheduled, .starting: state = .starting
            case let .failed(reason): state = .failed(reason: reason)
            }
            return HubPendingHire(
                id: pending.requestID, name: pending.hire.name, rank: pending.hire.rank, role: pending.hire.role,
                provider: pending.hire.provider, model: pending.hire.model, effort: pending.hire.effort,
                hirer: pending.hirer, state: state, colorIndex: pending.colorIndex
            )
        }
    }
}

// MARK: The permission ceiling

/// What a hire may do without asking, at most: the team's ceiling, which the person chooses
/// when they start the team and can change on the Details page.
enum HubHirePermissions: String, CaseIterable, Identifiable, Sendable {
    /// A hire starts with the rights the person's own new sessions get, never more than the
    /// member that hires it has.
    case withoutAsking
    /// A hire asks before it acts, whatever its hirer may do.
    case askFirst

    var id: String { rawValue }

    /// The ceiling of a team; of no team, the one a team starts with.
    init(of link: SessionLink?) {
        switch link?.hirePermissions {
        case .askFirst?: self = .askFirst
        case .withoutAsking?, nil: self = .withoutAsking
        }
    }

    /// The ceiling as the team keeps it.
    var forTeam: SessionLinkHirePermissions {
        switch self {
        case .withoutAsking: .withoutAsking
        case .askFirst: .askFirst
        }
    }
}

// MARK: What the person changes

extension TraceLinksModel {

    /// The person changes what the team's hires may do without asking.
    /// - Returns: Whether the team now has that ceiling.
    @discardableResult
    func hubSetHirePermissions(_ permissions: HubHirePermissions, in linkID: UUID) -> Bool {
        setHirePermissions(permissions.forTeam, in: linkID)
    }

    /// The person clears a hire whose start failed: it is written down no more.
    func hubClearFailedHire(_ requestID: String, in linkID: UUID) {
        forgetHire(requestID: requestID, in: linkID)
    }
}
