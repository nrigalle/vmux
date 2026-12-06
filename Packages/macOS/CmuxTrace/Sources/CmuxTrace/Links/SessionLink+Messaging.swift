public import Foundation

/// How messages move through a link: sending, delivery order, delivery results, pause and end.
extension SessionLink {
    /// Longest message accepted, in characters: longer content goes through a file.
    public static let maxMessageLength = 20_000
    /// The name that reaches every other member.
    public static let everyone = "all"

    /// Queues a member's message to another member, to several named ones (`"A,B"`), or to
    /// every other member it may write to with ``everyone``: one post, whose audience is fixed
    /// here, in the conversation of those members and the sender. A member it may not write to
    /// (``mayWrite(from:to:)``) refuses the whole message, saying whom to write to instead. A
    /// paused link still queues; an ended one refuses, and so does a member that left.
    /// A transport retry of one `cmux tell` carries that send's ``SessionLinkMessage/sendID``
    /// again: it gets the messages the send queued the first time, and nothing is queued twice.
    /// A new send (a new id, or none) is queued whatever its words: equal text never discards
    /// a deliberate repeat. A retry whose first messages are no longer in the log (pruned
    /// history) is queued again; retries come within seconds, pruning keeps the newest 200 posts.
    /// - Returns: The queued messages, one per recipient.
    public mutating func send(
        from panelID: UUID, to name: String, text: String, now: Date, makeID: () -> String, sendID: String? = nil
    ) throws(SessionLinkError) -> [SessionLinkMessage] {
        if let sendID {
            let earlier = log.filter { $0.from == panelID && $0.sendID == sendID }
            if !earlier.isEmpty { return earlier }
        }
        guard state != .ended else { throw .ended }
        guard let sender = member(inPanel: panelID) else { throw .notLinked }
        guard sender.isCurrent, sender.parking == nil else { throw .alreadyLeft(sender.name) }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { throw .emptyMessage }
        guard body.count <= Self.maxMessageLength else { throw .tooLong }
        if name.trimmingCharacters(in: .whitespacesAndNewlines).compare(Self.ownerAddress, options: .caseInsensitive) == .orderedSame {
            // The CEO can write to the person. Other members can answer a delivered message
            // from the person; a cancelled message grants no right to reply.
            guard sender.panelID == seatedCEO || log.contains(where: { $0.kind == .ownerMessage && $0.to == sender.panelID && !$0.isCancelled }) else {
                throw .ownerThroughCEO(ceo: seatedCEO.flatMap { member(inPanel: $0)?.name } ?? "CEO")
            }
            // The owner's message lands in the hub without terminal delivery.
            let message = SessionLinkMessage(id: uniqueID(from: makeID), kind: .message, from: sender.panelID, to: Self.ownerID, text: body, createdAt: now, state: .sent(at: now), audience: [Self.ownerID], sendID: sendID)
            log.append(message)
            return [message]
        }
        let recipients = try recipients(of: name, from: sender)
        var messages: [SessionLinkMessage] = []
        for recipient in recipients {
            let id = uniqueID(from: makeID, besides: messages)
            messages.append(SessionLinkMessage(
                id: id, kind: .message, from: sender.panelID, to: recipient.panelID, text: body, createdAt: now,
                postID: messages.first?.postID, audience: recipients.map(\.panelID), sendID: sendID
            ))
        }
        log += messages
        return messages
    }

    /// The members an address reaches for a sender, in the link's order: every other member
    /// for ``everyone``, else each name of a list separated by commas (a name holds no comma).
    /// The names are checked together: one that reaches nobody refuses the whole message, so
    /// a post never goes to a part of whom it was written for.
    private func recipients(of address: String, from sender: SessionLinkMember) throws(SessionLinkError) -> [SessionLinkMember] {
        let others = currentMembers.filter { $0.panelID != sender.panelID }
        if address.trimmingCharacters(in: .whitespacesAndNewlines).compare(Self.everyone, options: .caseInsensitive) == .orderedSame {
            // Everyone, for a member, is everyone it may write to.
            let reachable = others.filter { mayWrite(from: sender.panelID, to: $0.panelID) }
            // Nobody: the route instead, the person for the CEO (the coordinator's K1 correction).
            guard !reachable.isEmpty else {
                throw .outOfLine(recipient: Self.everyone, writeTo: sender.panelID == seated(ceo) ? [Self.ownerAddress] : writeInstead(of: sender.panelID))
            }
            return reachable
        }
        let names = address.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !names.isEmpty else { throw .unknownMember(name: address, members: others.map(\.name)) }
        var reached: Set<UUID> = []
        for name in names {
            guard let target = member(named: name) else {
                if let former = formerMember(named: name) { throw .alreadyLeft(former.name) }
                throw .unknownMember(name: name, members: others.map(\.name))
            }
            guard target.panelID != sender.panelID else { throw .toSelf }
            guard mayWrite(from: sender.panelID, to: target.panelID) else { throw .outOfLine(recipient: target.name, writeTo: writeInstead(of: sender.panelID)) }
            reached.insert(target.panelID)
        }
        return others.filter { reached.contains($0.panelID) }
    }

    /// Queues a message the person wrote in the hub for some members: one message each, all of
    /// one post. A paused link still queues; an ended one refuses.
    /// - Parameter recipients: The members' terminals; ones that are not in the team now are
    ///   left out.
    /// - Returns: The queued messages, one per recipient.
    public mutating func sendFromOwner(to recipients: [UUID], text: String, now: Date, makeID: () -> String) throws(SessionLinkError) -> [SessionLinkMessage] {
        guard state != .ended else { throw .ended }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { throw .emptyMessage }
        guard body.count <= Self.maxMessageLength else { throw .tooLong }
        let targets = currentMembers.filter { recipients.contains($0.panelID) }
        guard !targets.isEmpty else { throw .unknownMember(name: "", members: currentMembers.map(\.name)) }
        var messages: [SessionLinkMessage] = []
        for target in targets {
            let id = uniqueID(from: makeID, besides: messages)
            messages.append(SessionLinkMessage(id: id, kind: .ownerMessage, from: nil, to: target.panelID, text: body, createdAt: now, postID: messages.first?.postID, audience: targets.map(\.panelID)))
        }
        log += messages
        return messages
    }

    /// Keeps the person's initial assignment separate from machine introductions at every size.
    public var briefGoesToCEOAsOwnerMessage: Bool {
        let body = brief.trimmingCharacters(in: .whitespacesAndNewlines)
        return seated(ceo) != nil && !body.isEmpty
    }

    /// Queues the initial human assignment without applying the ordinary-message size limit.
    /// - Parameters:
    ///   - now: Creation time for the human message.
    ///   - makeID: Supplies a unique queue reference.
    public mutating func queueBriefForCEO(now: Date, makeID: () -> String) {
        guard state != .ended, briefGoesToCEOAsOwnerMessage, let ceo = seated(ceo) else { return }
        log.append(SessionLinkMessage(id: uniqueID(from: makeID), kind: .ownerMessage, from: nil,
            to: ceo, text: brief.trimmingCharacters(in: .whitespacesAndNewlines), createdAt: now, audience: [ceo]))
    }

    /// The other members a message's post went to, in the link's order: what the message's
    /// envelope tells its reader so nobody forwards what the others already have.
    public func otherRecipients(of message: SessionLinkMessage) -> [SessionLinkMember] {
        // The audience fixed at the send; for a message saved before it was kept, the post's
        // messages still in the log.
        let audience = message.audience ?? log.filter { $0.postID == message.postID }.map(\.to)
        let others = Set(audience).subtracting([message.to])
        return members.filter { others.contains($0.panelID) }
    }

    /// Finds an unused internal reference, bounding retries of a repeating generator.
    func uniqueID(from makeID: () -> String, besides pending: [SessionLinkMessage] = []) -> String {
        let taken = Set(log.map(\.id)).union(pending.map(\.id))
        var candidate = makeID()
        var attempt = 0
        while taken.contains(candidate) {
            attempt += 1
            candidate = attempt < 8 ? makeID() : Self.randomReference()
        }
        return candidate
    }

    /// Twelve lowercase hexadecimal characters: the form of a message's reference.
    public static func randomReference() -> String {
        String(UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "").prefix(12))
    }

    /// Queues launch briefs for provider delivery without inventing a sent outcome.
    public mutating func introduce(
        now: Date, makeID: () -> String,
        introducedAtLaunch: [UUID: SessionLinkLaunchIntroduction] = [:],
        introduction: (SessionLinkMember, _ reference: String) -> String
    ) {
        for member in currentMembers {
            if let given = introducedAtLaunch[member.panelID] {
                // The app prepared these facts before launch; delivery still needs a saved provider row.
                let id = log.contains(where: { $0.id == given.reference }) ? uniqueID(from: makeID) : given.reference
                log.append(SessionLinkMessage(
                    id: id, kind: .introduction, from: nil, to: member.panelID, text: given.text, createdAt: now, state: .queued
                ))
                continue
            }
            let id = uniqueID(from: makeID)
            log.append(SessionLinkMessage(
                id: id, kind: .introduction, from: nil, to: member.panelID, text: introduction(member, id), createdAt: now
            ))
        }
    }

    /// Delivers introductions and plain messages in order, holding later sends during an attempt.
    /// While paused only the owner's message to the CEO goes; ended or absent members get none.
    public func nextDelivery(to panelID: UUID) -> SessionLinkMessage? {
        guard state != .ended, let member = currentMember(inPanel: panelID) else { return nil }
        // Nothing wakes a parked agent: its messages wait and go once it is back (L15).
        guard member.parking == nil else { return nil }
        if log.contains(where: { $0.to == panelID && $0.isUnresolved && !$0.isPending }) { return nil }
        if case .paused = state {
            guard panelID == seated(ceo) else { return nil }
            return log.first { $0.to == panelID && $0.kind == .ownerMessage && $0.isPending }
        }
        return log.first { $0.to == panelID && $0.isPending && $0.kind == .introduction }
            ?? log.first { $0.to == panelID && $0.isPending }
    }

    /// Records that the app is about to type a message, before its first keystroke.
    /// - Parameter typedText: The exact text about to be typed.
    /// - Returns: False when the message is not waiting any more (already typed, or cancelled).
    @discardableResult
    public mutating func markAttempted(_ messageID: String, at date: Date, typedText: String? = nil) -> Bool {
        guard let index = log.firstIndex(where: { $0.id == messageID }), log[index].isPending else { return false }
        log[index].state = .attempted(at: date)
        log[index].typedText = typedText
        return true
    }

    /// Records that the message was typed and Enter pressed: it is sent, and nothing follows
    /// it any further (item 63).
    public mutating func markSent(_ messageID: String, at date: Date) {
        guard let index = log.firstIndex(where: { $0.id == messageID }) else { return }
        switch log[index].state {
        case .queued, .attempted:
            log[index].state = .sent(at: date)
        default: break
        }
    }

    /// Why a message dropped by the end of its link reads as cancelled.
    public static let endedReason = "The link ended."

    /// Stops deliveries; turns in progress continue. The pause is recorded with when and why.
    public mutating func pause(_ reason: PauseReason, now: Date = Date()) {
        guard state == .active else { return }
        state = .paused(reason: reason)
        pauses.append(SessionLinkPause(reason: reason, pausedAt: now))
        if pauses.count > Self.pausesKept { pauses.removeFirst(pauses.count - Self.pausesKept) }
    }

    /// Delivers again. Nobody is told: the pause decided nothing (wave M, the Resume loop of 7 Oct).
    /// A team that is not paused is left as it is.
    public mutating func resume(now: Date = Date()) {
        guard case .paused = state else { return }
        state = .active
        if let open = pauses.lastIndex(where: { $0.resumedAt == nil }) { pauses[open].resumedAt = now }
    }

    /// Why a load takes back a text an earlier build left waiting that this one no longer sends.
    public static let retiredNoticeReason = "Not sent · this version no longer sends it"

    /// Cancels pending notices whose text identifies an unsupported automatic action.
    /// Messages already typed into a terminal remain untouched.
    mutating func retireNoticesOfAnEarlierBuild() {
        let retired = ["Message delivery resumed. Pausing delivery changes no plan decision.", " is due: ", ") from \"", "Rehire request ", "Before your turn ends:",
                       "From cmux: Regular check", " has not started after ", "and only your user can answer it there."]
        for index in log.indices where log[index].kind == .notice && log[index].isPending && log[index].typedText == nil && retired.contains(where: log[index].text.contains) {
            log[index].state = .cancelled(reason: Self.retiredNoticeReason)
        }
    }

    /// Most pauses a team keeps, the newest.
    static let pausesKept = 50

    /// Ends the link: queued messages are dropped, hires being started fail, returns on their way
    /// are called off (the member stays parked, its conversation kept; turn 71), the log stays.
    public mutating func end() {
        failHiresBeingStarted(reason: Self.teamEndedReason)
        for index in members.indices where members[index].isCurrent {
            guard let parking = members[index].parking else { continue }
            if parking.phase == .failed && parking.failedDuring == .bringingBack {
                members[index].parking?.phase = .parked
                members[index].parking?.failedDuring = nil
                members[index].parking?.failure = nil
            }
        }
        state = .ended
        for index in log.indices where log[index].isPending {
            log[index].state = .cancelled(reason: Self.endedReason)
        }
    }

    /// Gives a member to the person, or back to the link.
}
