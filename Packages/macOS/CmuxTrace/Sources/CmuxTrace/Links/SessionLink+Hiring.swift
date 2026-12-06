public import Foundation

/// Durable hires use fixed role rights and actual worker capacity.
extension SessionLink {
    /// Returns the fixed roles this current, active member may hire.
    public func mayHire(_ panelID: UUID) -> Set<SessionLinkRole> {
        currentMember(inPanel: panelID).map(hiringLevels(of:)) ?? []
    }

    /// The levels a member may hire in this team, by its seat, its level and its leave alone:
    /// also for a member that is about to join.
    func hiringLevels(of member: SessionLinkMember) -> Set<SessionLinkRole> {
        // A member let go, or on its way out or back, hires nobody (N2).
        guard state != .ended, member.isCurrent, member.parking == nil else { return [] }
        if seat(of: member.panelID) == .ceo { return SessionLinkHiringRights.ofSeats }
        if seat(of: member.panelID) == .cto { return [] }
        guard member.rank == .technicalLead else { return [] }
        return SessionLinkHiringRights.byLevel[.technicalLead] ?? []
    }

    /// The hires that hold a place in the team without being members yet: accepted, and not
    /// failed.
    public var hiresBeingStarted: [SessionLinkPendingHire] {
        pendingHires.filter { !$0.isFailed }
    }

    /// The hire written down under a request id that the team still shows, failed or not; nil
    /// once it is a member, once its failure was put away, and for a request the team does
    /// not know.
    public func pendingHire(requestID: String) -> SessionLinkPendingHire? {
        pendingHires.first { $0.requestID == requestID }
    }

    /// The failed hire a request ended as, whether its failure is still shown or was put away:
    /// what tells that the request is used, and how it ended.
    func failedHire(requestID: String) -> SessionLinkPendingHire? {
        pendingHires.first { $0.requestID == requestID && $0.isFailed } ?? putAwayHires.first { $0.requestID == requestID }
    }

    /// Takes failed hires off what the team shows, keeping them for their requests: a request
    /// that was accepted once stays used whatever becomes of its failure's row. Of the hires
    /// put away, only the newest ``SessionLink/putAwayHiresKept`` are kept.
    private mutating func putAway(where isLeaving: (SessionLinkPendingHire) -> Bool) {
        putAwayHires += pendingHires.filter { $0.isFailed && isLeaving($0) }
        pendingHires.removeAll { $0.isFailed && isLeaving($0) }
        if putAwayHires.count > Self.putAwayHiresKept { putAwayHires.removeFirst(putAwayHires.count - Self.putAwayHiresKept) }
    }

    /// The member that was hired under a request id, in the team now or not.
    public func member(hiredUnder requestID: String) -> SessionLinkMember? {
        members.first { $0.hireRequestID == requestID }
    }

    /// Why a hire cannot be accepted, nil when it can: every check, and no change.
    ///
    /// In this order: the team ended; the one that asks is not in it; it may not hire at that
    /// level; a technical lead is asked for with no CTO seated; the team is paused
    /// by the person; the team is full, hires being started included; the name cannot be used
    /// or is taken; the level may not run that model at that effort; the model is not installed.
    /// - Parameters:
    ///   - limit: Most members the team holds, see ``SessionLink/defaultMemberLimit``.
    ///   - installedModels: The ids of the models this Mac can start.
    ///   - rule: What each level may run.
    public func hireProblem(
        _ hire: SessionLinkHire, by hirer: UUID, installedModels: Set<String>, rule: SessionLinkHiringRule = .standard
    ) -> SessionLinkError? {
        guard state != .ended else { return .ended }
        guard let asking = member(inPanel: hirer) else { return .notLinked }
        guard asking.isCurrent else { return .alreadyLeft(asking.name) }
        let levels = mayHire(hirer)
        guard levels.contains(hire.rank) else {
            let whoCan = currentMembers.filter { $0.panelID != hirer && mayHire($0.panelID).contains(hire.rank) }.map(\.name)
            return .mayNotHire(SessionLinkHiringRights.refusal(of: hire.rank, levels: levels, whoCan: whoCan))
        }
        if let problem = hireStaffingProblem(rank: hire.rank, by: hirer) { return problem }
        guard isActive else { return .mayNotHire(Self.pausedReason) }
        // Parked members free their room until they are brought back (turn 68).
        guard SessionLinkName.problem(in: hire.name) == nil else { return .invalidName(hire.name) }
        // The name of a member that left is free again; one a hire being started will take is not.
        let taken = currentMembers.map(\.name) + hiresBeingStarted.map(\.hire.name)
        guard !taken.contains(where: { Self.isSameName($0, hire.name) }) else { return .duplicateName(hire.name) }
        return rule.problem(in: hire, installedModels: installedModels)
    }

    /// Whether two names would be told apart by nobody: the same ignoring case and accents,
    /// as a name is looked up.
    static func isSameName(_ one: String, _ other: String) -> Bool {
        one.compare(other, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    /// Accepts a hire and writes it down, before anything is opened for it, with its place in
    /// active step, creating the step on its first lead. From then on it holds its name and color.
    ///
    /// Asked again under the same request id, the answer is the hire as it stands now, failed
    /// or not, and nothing changes: a command that is sent twice hires once.
    /// - Parameter requestID: The id of the request, which its sender repeats when it retries.
    /// - Throws: What ``hireProblem(_:by:limit:installedModels:rule:)`` finds;
    ///   ``SessionLinkError/alreadyHired(_:)`` when that request's hire is already a member,
    ///   ``SessionLinkError/alreadyLeft(_:)`` when it was one and left;
    ///   ``SessionLinkError/mayNotHire(_:)`` when the id was used for another hire.
    @discardableResult
    public mutating func scheduleHire(
        _ hire: SessionLinkHire, by hirer: UUID, requestID: String, installedModels: Set<String>, now: Date,
        makeID: () -> String = SessionLink.randomReference, rule: SessionLinkHiringRule = .standard
    ) throws(SessionLinkError) -> SessionLinkPendingHire {
        if let known = pendingHire(requestID: requestID) ?? failedHire(requestID: requestID) {
            guard known.hire == hire, known.hirer == hirer else { throw .mayNotHire(Self.requestReusedReason) }
            return known
        }
        if let done = member(hiredUnder: requestID) { throw Self.alreadyDone(done) }
        if let problem = hireProblem(hire, by: hirer, installedModels: installedModels, rule: rule) { throw problem }
        // A new try takes the place of the ones of that name that failed: their rows go, their
        // requests stay used.
        putAway { Self.isSameName($0.hire.name, hire.name) }
        let pending = SessionLinkPendingHire(requestID: requestID, hire: hire, hirer: hirer, scheduledAt: now, colorIndex: nextColorIndex())
        pendingHires.append(pending)
        return pending
    }

    /// Changes what the team's hires may start with, the person's choice.
    /// - Returns: Whether the team now has those permissions; false for a team that ended.
    @discardableResult
    public mutating func setHirePermissions(_ permissions: SessionLinkHirePermissions) -> Bool {
        guard state != .ended else { return false }
        hirePermissions = permissions
        return true
    }

    /// Records that the app starts a hire now: it opens its terminal and starts its agent. A
    /// hire that is starting is never started a second time.
    /// - Throws: As ``completeHire(requestID:panelID:sessionID:now:makeID:introducedAtLaunch:introduction:)``
    ///   for a request that cannot go on.
    /// - Parameter now: When it starts, what its task's launch is counted from.
    @discardableResult
    public mutating func beginHire(requestID: String, now: Date = Date()) throws(SessionLinkError) -> SessionLinkPendingHire {
        let index = try indexOfHireBeingStarted(requestID)
        if let problem = hireMayStart(requestID: requestID) { throw problem }
        pendingHires[index].state = .starting
        return pendingHires[index]
    }

    /// The introduction a hire's agent is to be given on its command line, before the app
    /// starts it: built as it would be at its joining, for a member of its name and level
    /// under its hirer, with a reference no message of the team has. Nothing is written in the
    /// team: the app keeps it, and gives it back when the hire joins.
    /// - Parameter workingRules: The person's working rules the text carries, kept with it.
    /// - Throws: As ``beginHire(requestID:)`` for a request that cannot go on.
    public func introductionForLaunch(
        requestID: String, now: Date, makeID: () -> String,
        introduction: (SessionLinkMember, _ reference: String) -> String
    ) throws(SessionLinkError) -> SessionLinkLaunchIntroduction {
        let pending = pendingHires[try indexOfHireBeingStarted(requestID)]
        let hire = pending.hire
        // The member it will be, in a terminal it does not have yet: the text names none.
        let member = SessionLinkMember(
            panelID: UUID(), sessionID: nil, provider: hire.provider, name: hire.name, role: hire.role,
            supervisor: pending.hirer, rank: hire.rank, colorIndex: pending.colorIndex, hiredAt: now, model: hire.model, effort: hire.effort,
            hireRequestID: requestID
        )
        let reference = uniqueID(from: makeID)
        // A shell gives a command its argument without trailing line breaks: kept the same, so
        // the text written down is the text the agent gets.
        var text = introduction(member, reference)
        while text.last?.isNewline == true { text.removeLast() }
        return SessionLinkLaunchIntroduction(reference: reference, text: text)
    }

    /// Makes a hire a member, once its agent runs in its terminal: it reports to the member
    /// that hired it, at the level it was hired at, with the color kept for it. Its
    /// introduction is queued, the first thing it will be typed; or, when its agent was given
    /// it on its command line (`introducedAtLaunch`), recorded as submitted under that
    /// reference. The hire is written in the team's history. Only from here on is anything
    /// deliverable to it.
    ///
    /// Completed again for the same terminal, it answers that member and changes nothing.
    /// - Parameters:
    ///   - sessionID: The session it runs, nil while the app does not know it.
    ///   - introduction: Builds its introduction from the member and the message's reference.
    /// - Throws: ``SessionLinkError/ended`` for a team that ended;
    ///   ``SessionLinkError/alreadyHired(_:)`` when that request's hire is a member in another
    ///   terminal; ``SessionLinkError/mayNotHire(_:)`` with the reason when no hire waits
    ///   under that request, when it failed, or when the terminal already holds or held a
    ///   member of the team.
    @discardableResult
    public mutating func completeHire(
        requestID: String, panelID: UUID, sessionID: SessionID?, now: Date, makeID: () -> String,
        introducedAtLaunch: SessionLinkLaunchIntroduction? = nil,
        introduction: (SessionLinkMember, _ reference: String) -> String
    ) throws(SessionLinkError) -> SessionLinkMember {
        if let done = member(hiredUnder: requestID), done.panelID == panelID { return done }
        let index = try indexOfHireBeingStarted(requestID)
        // Its step may have ended, or its place gone, since it started (turn 68).
        if let problem = hireMayStart(requestID: requestID) { throw problem }
        // A member is its terminal: one that left keeps it, with what it wrote.
        guard member(inPanel: panelID) == nil else { throw .mayNotHire(Self.terminalTakenReason) }
        let pending = pendingHires.remove(at: index)
        let hire = pending.hire
        let member = SessionLinkMember(
            panelID: panelID, sessionID: sessionID, provider: hire.provider, name: hire.name, role: hire.role,
            supervisor: pending.hirer, rank: hire.rank, colorIndex: pending.colorIndex, hiredAt: now, model: hire.model, effort: hire.effort,
            hireRequestID: requestID
        )
        var joining = member
        members.append(joining)
        if let given = introducedAtLaunch {
            // A launch only prepares the brief; provider records establish delivery.
            let id = log.contains(where: { $0.id == given.reference }) ? uniqueID(from: makeID) : given.reference
            log.append(SessionLinkMessage(
                id: id, kind: .introduction, from: nil, to: panelID, text: given.text, createdAt: now, state: .queued
            ))
        } else {
            let id = uniqueID(from: makeID)
            log.append(SessionLinkMessage(
                id: id, kind: .introduction, from: nil, to: panelID, text: introduction(member, id), createdAt: now
            ))
        }
        let hirer = self.member(inPanel: pending.hirer)?.name ?? Self.someone
        record(.hired(member: panelID, by: pending.hirer), text: "\(hirer) hired \(member.name)", now: now, makeID: makeID)
        // As the team holds it now: with the rules its introduction told it.
        return currentMember(inPanel: panelID) ?? joining
    }

    /// Records that a hire could not be started, and why. It stays in the team as failed, for
    /// the person to read, and holds neither a place nor its name any more. Of the hires that
    /// failed only the newest ``SessionLink/failedHiresKept`` are shown; older ones are put away.
    /// - Returns: The hire as it stands, with the reason of its first failure; nil for a
    ///   request under which no hire is shown (unknown, already a member, or put away).
    @discardableResult
    public mutating func failHire(requestID: String, reason: String, now: Date = Date()) -> SessionLinkPendingHire? {
        guard let index = pendingHires.firstIndex(where: { $0.requestID == requestID }) else { return nil }
        guard !pendingHires[index].isFailed else { return pendingHires[index] }
        pendingHires[index].state = .failed(reason: reason)
        let failed = pendingHires[index]
        // The oldest failures are put away, never the one that was just recorded.
        let others = pendingHires.filter { $0.isFailed && $0.requestID != requestID }.map(\.requestID)
        let leaving = Set(others.dropLast(Self.failedHiresKept - 1))
        if !leaving.isEmpty { putAway { leaving.contains($0.requestID) } }
        return failed
    }

    /// Puts a failed hire away: the person read it, or the app closed what it had opened for
    /// it. It is no longer shown, and its request stays used. A hire that did not fail is not
    /// put away: something may be open for it.
    /// - Returns: Whether one was taken off what the team shows.
    @discardableResult
    public mutating func forgetHire(requestID: String) -> Bool {
        guard pendingHires.contains(where: { $0.requestID == requestID && $0.isFailed }) else { return false }
        putAway { $0.requestID == requestID }
        return true
    }

    /// Fails every hire being started that a member asked for, or all of them with nil: that
    /// member left, or the team ended, and nothing may join through them.
    mutating func failHiresBeingStarted(by hirer: UUID? = nil, reason: String, now: Date = Date()) {
        for pending in hiresBeingStarted where hirer == nil || pending.hirer == hirer {
            failHire(requestID: pending.requestID, reason: reason, now: now)
        }
    }

    /// Where the hire being started under a request id stands in ``pendingHires``.
    private func indexOfHireBeingStarted(_ requestID: String) throws(SessionLinkError) -> Int {
        guard state != .ended else { throw .ended }
        if let done = member(hiredUnder: requestID) { throw Self.alreadyDone(done) }
        // Shown or put away, a failure is the end of its request.
        if case let .failed(reason)? = failedHire(requestID: requestID)?.state { throw .mayNotHire("That hire failed: \(reason)") }
        guard let index = pendingHires.firstIndex(where: { $0.requestID == requestID }) else { throw .mayNotHire(Self.noSuchHireReason) }
        return index
    }

    /// What a request is told when its hire was made a member before: that it is in the team,
    /// or that it left. Either way the request hires nobody again.
    static func alreadyDone(_ member: SessionLinkMember) -> SessionLinkError {
        member.isCurrent ? .alreadyHired(member.name) : .alreadyLeft(member.name)
    }

    /// Writes something that happened to the team in its history. It is for the hub alone:
    /// addressed to the person and settled at once, so it is never delivered nor typed, and
    /// being a text of the app it is no post and is never counted as unread.
    /// - Parameter text: The event in plain words, for where it cannot be laid out.
    mutating func record(_ event: SessionLinkEvent, text: String, now: Date, makeID: () -> String) {
        log.append(SessionLinkMessage(id: uniqueID(from: makeID), kind: .event, from: nil, to: Self.ownerID, text: text, createdAt: now, state: .sent(at: now), event: event))
    }

    /// The name written for a member the team no longer knows.
    static let someone = "A member"
    /// Why a request id that names another hire is refused.
    static let requestReusedReason = "That request was already used for another hire."
    /// Why a request that names no hire is refused.
    static let noSuchHireReason = "No hire is waiting under that request."
    /// Why a terminal that holds or held a member takes no hire.
    static let terminalTakenReason = "That terminal already holds a member of the team."
    /// Why the hires a member asked for fail when it leaves: its name goes in front.
    static let hirerLeftReason = "left the team before this hire was started."
    /// Why nothing is hired while the team is paused.
    static let pausedReason = "This team is paused: nothing is hired until your user lets it run again."
    /// Why the hires being started fail when the team ends.
    static let teamEndedReason = "The team ended before this hire was started."
}
