public import Foundation

/// The actual outcome shown in the roster.
public enum SessionLinkMemberStatus: Sendable, Hashable {
    case onTeam, parked, failed, ended
    /// Cleanup has been requested, but process exit and terminal closure are not confirmed.
    case retiring
}

/// A saved conversation kept after Let go, or a visible start/stop failure.
public struct SessionLinkParking: Sendable, Hashable, Codable {
    public enum Phase: String, Sendable, Hashable, Codable {
        case parked, failed
        /// An in-flight cleanup; restoring it produces a retryable interrupted-operation failure.
        case lettingGo
    }
    public enum Operation: String, Sendable, Hashable, Codable { case lettingGo, bringingBack }
    public var phase: Phase
    public var failedDuring: Operation?
    public var failure: String?
    public internal(set) var by: UUID?
    public let why: String?
    public let sessionID: SessionID?
    public let at: Date

    /// Keeps the conversation and actual outcome without an inferred checkpoint.
    public init(phase: Phase, by: UUID?, why: String?, sessionID: SessionID?, at: Date, failedDuring: Operation? = nil, failure: String? = nil) {
        self.phase = phase
        self.by = by
        self.why = why
        self.sessionID = sessionID
        self.at = at
        self.failedDuring = failedDuring
        self.failure = failure
    }

    private enum CodingKeys: String, CodingKey { case phase, failedDuring, failure, by, why, sessionID, at }
    private struct Ignored: Decodable {
        /// Accepts the payload of an older enum case without using it.
        init(from decoder: any Decoder) throws {}
    }

    /// Reads older phases as let go or an interrupted operation, never auto-resuming them.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let word = (try? c.decode(String.self, forKey: .phase)) ?? (try? c.decode([String: Ignored].self, forKey: .phase))?.keys.first ?? "parked"
        phase = word == "failed" || word == "lettingGo" || word == "bringingBack" ? .failed : .parked
        failedDuring = try c.decodeIfPresent(Operation.self, forKey: .failedDuring) ?? Operation(rawValue: word)
        failure = try c.decodeIfPresent(String.self, forKey: .failure)
        if phase == .failed, failure == nil { failure = String(localized: "trace.team.lifecycle.interruptedOperation", defaultValue: "The app stopped before this operation completed.") }
        by = try c.decodeIfPresent(UUID.self, forKey: .by)
        why = try c.decodeIfPresent(String.self, forKey: .why)
        sessionID = try c.decodeIfPresent(SessionID.self, forKey: .sessionID)
        at = try c.decodeIfPresent(Date.self, forKey: .at) ?? .distantPast
    }
}

/// Staffing, a step's end, let go and bring back (wave M, M1).
extension SessionLink {
    /// Why a seat is never let go.
    public static let letGoSeatReason = "The CEO and the CTO are never let go: they run the team."
    /// Why a hire whose step ended, or whose lead left the step, does not start.
    public static let stepEndedHireReason = "Its step ended, or its lead left the step, before it started."

    /// Why a member may not let go or bring back another.
    public static func letGoRefusal(of name: String) -> String {
        "Only your user, the CEO, the CTO, or the technical lead \(name) works for, lets it go or brings it back."
    }

    /// Why a member with no conversation kept is not brought back: never a fresh one.
    public static func noSessionToResumeReason(of name: String) -> String {
        "\"\(name)\" left no conversation to resume, so it is not brought back: a fresh session would not be it. Hire anew if it is needed."
    }

    // MARK: Staffing

    public static let teamFolderReasonStart = "The team folder could not be made"

    /// Explains a folder failure before anything starts.
    public static func teamFolderReason(path: String, detail: String) -> String {
        "\(teamFolderReasonStart) at \(path): \(detail). Nothing was started; fix it, then try again."
    }

    /// Requires technical oversight without imposing an arbitrary worker-count ceiling.
    func hireStaffingProblem(rank: SessionLinkRole, by _: UUID) -> SessionLinkError? {
        if rank == .technicalLead { return seatedCTO == nil ? .mayNotHire("Choose a CTO before hiring a technical lead.") : nil }
        return nil
    }

    /// Rechecks the hire's step and hirer before launch and completion, including after reload.
    public func hireMayStart(requestID: String) -> SessionLinkError? {
        guard state != .ended else { return .ended }
        if let done = member(hiredUnder: requestID) { return Self.alreadyDone(done) }
        if case let .failed(reason)? = failedHire(requestID: requestID)?.state { return .mayNotHire("That hire failed: \(reason)") }
        guard let pending = pendingHire(requestID: requestID) else { return .mayNotHire(Self.noSuchHireReason) }
        guard mayHire(pending.hirer).contains(pending.hire.rank), pending.hire.rank != .technicalLead || seatedCTO != nil else {
            return .mayNotHire(Self.stepEndedHireReason)
        }
        return nil
    }

    /// Starts retirement of one lead's supervisor subtree, preserving independent branches.
    ///
    /// Without a branch, only a single eligible lead is unambiguous. Failed or unfinished
    /// cleanup remains in the returned scope so the host can retry it. Whole-team finish is
    /// a separate operation. A member is parked only after host confirmation.
    /// - Parameter branch: The current technical lead whose branch has finished.
    /// - Returns: Members whose owned process and terminal still need verified cleanup.
    /// - Throws: An authorization or ambiguity error before changing any member.
    @discardableResult
    public mutating func endStep(branch: UUID? = nil, by panelID: UUID, now: Date, makeID: () -> String = SessionLink.randomReference) throws(SessionLinkError) -> [UUID] {
        guard state != .ended else { throw .ended }
        guard seat(of: panelID) != nil else { throw .mayNotHire("Only the CEO or the CTO ends a step.") }
        let leads = currentMembers.filter { seat(of: $0.panelID) == nil && level(of: $0) == .technicalLead }
        let root: SessionLinkMember
        if let branch {
            guard let lead = leads.first(where: { $0.panelID == branch }) else {
                throw .refused("Choose a current technical lead to end its branch.")
            }
            root = lead
        } else {
            let eligible = leads.filter { lead in
                let scope = branchMembers(under: lead.panelID)
                return currentMembers.contains { scope.contains($0.panelID) && $0.parking?.phase != .parked }
                    || hiresBeingStarted.contains { scope.contains($0.hirer) }
            }
            guard eligible.count <= 1 else { throw .refused("Several branches are active. Name the technical lead whose branch has finished.") }
            guard let lead = eligible.first else { return [] }
            root = lead
        }
        let scope = branchMembers(under: root.panelID)
        var gone: [UUID] = []
        for index in members.indices where members[index].isCurrent && scope.contains(members[index].panelID) && members[index].parking?.phase != .parked {
            if members[index].parking?.phase != .lettingGo {
                members[index].parking = SessionLinkParking(phase: .lettingGo, by: panelID, why: "Its branch ended.", sessionID: members[index].parking?.sessionID ?? members[index].sessionID, at: now)
            }
            gone.append(members[index].panelID)
        }
        for hirer in scope { failHiresBeingStarted(by: hirer, reason: Self.stepEndedHireReason, now: now) }
        let name = member(inPanel: panelID)?.name ?? Self.someone
        if !gone.isEmpty { record(.stepEnded(by: panelID), text: "\(name) ended the branch led by \(root.name)", now: now, makeID: makeID) }
        return gone
    }

    /// Follows saved supervisor ownership with a visited set, never crossing a permanent seat.
    private func branchMembers(under lead: UUID) -> Set<UUID> {
        var scope: Set<UUID> = [lead]
        var frontier = [lead]
        let staff = currentMembers.filter { seat(of: $0.panelID) == nil }
        while let supervisor = frontier.popLast() {
            for member in staff where member.supervisor == supervisor && scope.insert(member.panelID).inserted {
                frontier.append(member.panelID)
            }
        }
        return scope
    }

    // MARK: Let go and bring back

    /// The level a member acts with now, for tool and permission checks: its level while it is
    /// on the team, nil from the moment it is asked to go until it is back (lab check 1, N2).
    public func actingRank(of panelID: UUID) -> SessionLinkRole? {
        guard let member = currentMember(inPanel: panelID), member.parking == nil else { return nil }
        return level(of: member)
    }

    /// A member's parking in a few words for another agent or the roster: "being let go",
    /// "let go", "coming back", or what failed and why; nil while it is on the team (N2).
    public func parkingWords(of panelID: UUID) -> String? {
        guard let parking = currentMember(inPanel: panelID)?.parking else { return nil }
        switch parking.phase {
        case .lettingGo: return "being let go"
        case .parked: return "let go"
        case .failed:
            let what = parking.sessionID == nil && parking.failedDuring == .bringingBack ? "start failed"
                : parking.failedDuring == .bringingBack ? "bring back failed" : "let go failed"
            return parking.failure.map { "\(what): \($0)" } ?? what
        }
    }

    /// Where a member stands, for the roster.
    public func status(of panelID: UUID) -> SessionLinkMemberStatus {
        guard let member = member(inPanel: panelID), member.isCurrent, state != .ended else { return .ended }
        switch member.parking?.phase {
        case nil: return .onTeam
        case .lettingGo?: return .retiring
        case .parked?: return .parked
        case .failed?: return .failed
        }
    }

    /// Lets a member go: its conversation is kept, the app stops its verified process, then
    /// ``confirmLetGo(_:now:)``. Its messages wait. Already on its way out or parked: nothing changes.
    /// - Throws: ``SessionLinkError/refused(_:)`` with ``letGoSeatReason`` or ``letGoRefusal(of:)``.
    public mutating func letGo(_ panelID: UUID, by actor: SessionLinkActor, why: String?, now: Date) throws(SessionLinkError) {
        let index = try staffable(panelID, by: actor)
        guard seat(of: panelID) == nil else { throw .refused(Self.letGoSeatReason) }
        for message in log.indices where log[message].to == panelID && log[message].isPending
            && log[message].kind == .notice && log[message].text.hasPrefix("From cmux: The team rules were replaced.") {
            log[message].state = .cancelled(reason: "let go")
        }
        guard members[index].parking == nil || members[index].parking?.phase == .failed else { return }
        let by: UUID? = if case let .member(asking) = actor { asking } else { nil }
        let reason = why?.trimmingCharacters(in: .whitespacesAndNewlines)
        members[index].parking = SessionLinkParking(
            phase: .lettingGo, by: by, why: reason?.isEmpty == false ? reason : nil, sessionID: members[index].parking?.sessionID ?? members[index].sessionID, at: now
        )
    }

    /// Confirms a completed stop without starting any other operation.
    @discardableResult
    public mutating func confirmLetGo(_ panelID: UUID, now: Date) -> Bool {
        guard let index = currentIndex(panelID), members[index].parking != nil else { return false }
        members[index].parking?.phase = .parked
        members[index].parking?.failure = nil
        members[index].parking?.failedDuring = nil
        return true
    }

    /// Checks permission, saved conversation and the worker's active supervisor before resuming.
    public mutating func bringBack(_ panelID: UUID, by actor: SessionLinkActor, now: Date) throws(SessionLinkError) {
        let index = try staffable(panelID, by: actor)
        guard isActive else { throw .refused("The team is paused or ended.") }
        guard let parking = members[index].parking, parking.phase == .parked || parking.failedDuring == .bringingBack else { return }
        guard parking.sessionID != nil else { throw .refused(Self.noSessionToResumeReason(of: members[index].name)) }
        try checkReturn(of: index)
    }

    /// A returning worker needs its active technical lead.
    private func checkReturn(of index: Int) throws(SessionLinkError) {
        let member = members[index]
        if level(of: member) == .worker {
            guard let lead = member.supervisor, actingRank(of: lead) == .technicalLead else { throw .mayNotHire("Its technical lead is not on the team.") }
        }
    }

    /// The members whose processes run or may still run.
    public var runningMembers: [SessionLinkMember] {
        currentMembers.filter { $0.parking == nil || $0.parking?.phase == .lettingGo || $0.parking?.failedDuring == .lettingGo }
    }

    /// Records that a member runs its same conversation again: what waited for it goes, once.
    /// - Returns: Whether it was on its way back.
    @discardableResult
    public mutating func confirmBroughtBack(_ panelID: UUID, now: Date) -> Bool {
        guard let index = currentIndex(panelID), members[index].parking != nil else { return false }
        members[index].parking = nil
        return true
    }

    /// Records a failed start or stop with its real cause.
    @discardableResult
    public mutating func parkingFailed(_ panelID: UUID, during: SessionLinkParking.Operation, reason: String, now: Date) -> Bool {
        guard let index = currentIndex(panelID) else { return false }
        if members[index].parking == nil {
            members[index].parking = SessionLinkParking(phase: .failed, by: nil, why: nil, sessionID: members[index].sessionID, at: now)
        }
        members[index].parking?.phase = .failed
        members[index].parking?.failedDuring = during
        members[index].parking?.failure = reason
        return true
    }

    /// The index of a member in the team now.
    private func currentIndex(_ panelID: UUID) -> Int? {
        members.firstIndex { $0.panelID == panelID && $0.isCurrent }
    }

    /// The index of a member in the team now that `actor` may let go or bring back: the person,
    /// a seat, or the technical lead of a worker.
    private func staffable(_ panelID: UUID, by actor: SessionLinkActor) throws(SessionLinkError) -> Int {
        guard state != .ended else { throw .ended }
        guard let index = members.firstIndex(where: { $0.panelID == panelID }) else { throw .notLinked }
        guard members[index].isCurrent else { throw .alreadyLeft(members[index].name) }
        guard case let .member(asking) = actor else { return index }
        if seat(of: asking) != nil { return index }
        // Its lead, while it acts with its level: one let go, or on its way out or back, has none (turn 73).
        if actingRank(of: asking) == .technicalLead, supervisor(of: panelID) == asking { return index }
        throw .refused(Self.letGoRefusal(of: members[index].name))
    }


}
