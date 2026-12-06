/// A fixed team command refused, in words its caller can act on.
public enum SessionLinkError: Error, Sendable, Hashable {
    /// The sender's terminal belongs to no link.
    case notLinked
    /// The link ended.
    case ended
    /// No other member has that name; the names it has.
    case unknownMember(name: String, members: [String])
    /// A member tried to message itself.
    case toSelf
    /// The message is empty.
    case emptyMessage
    /// The message is longer than ``SessionLink/maxMessageLength``.
    case tooLong
    /// A member's name breaks the rules of ``SessionLinkName``.
    case invalidName(String)
    /// Two members would share a name, ignoring case.
    case duplicateName(String)
    /// A member other than the CEO wrote to the person, who had not written to it.
    case ownerThroughCEO(ceo: String)
    /// What was asked breaks a rule of the team; the rule and the way through, in one sentence.
    case refused(String)
    /// The app could not save what was asked, so it did not do it.
    case notSaved
    /// A member may not hire, or not at that level; why, in a sentence for it. It also carries
    /// ``removedByOwnerOnly``, another rule of the team's staff said in one plain sentence.
    case mayNotHire(String)
    /// The model or the effort asked is not one a hire of that level may run; what it may.
    case modelNotAllowed(rank: SessionLinkRole, allowed: [String])
    /// The model is not installed on this Mac; its id. No other model is started in its place.
    case modelNotInstalled(String)
    /// The member named has left the team; its name.
    case alreadyLeft(String)
    /// The hire asked under that request id is already a member; its name.
    case alreadyHired(String)
    /// A member wrote to one outside its line; whom it may write to instead, the member it
    /// reports to first.
    case outOfLine(recipient: String, writeTo: [String])

    /// The explanation printed to the agent in its terminal.
    public var explanation: String {
        switch self {
        case .notLinked: return "This session is not linked to another session."
        case .ended: return "This link has ended."
        case let .unknownMember(name, members):
            return members.isEmpty
                ? "No member is called \"\(name)\": nobody else is in the team."
                : "No member is called \"\(name)\". Members: \(members.joined(separator: ", "))."
        case .toSelf: return "A session cannot message itself."
        case .emptyMessage: return "The message is empty."
        case .tooLong: return "The message is too long: keep it under \(SessionLink.maxMessageLength) characters, or write it to a file and send the path."
        case let .invalidName(name): return "\"\(name)\" cannot be a member's name: use letters, digits, spaces and - _ . : only, at most \(SessionLinkName.maxLength) characters, not \"all\", \"cmux\" or \"your user\"."
        case let .duplicateName(name): return "Two members cannot both be called \"\(name)\"."
        case .notSaved: return "Not done: the app could not save it. Nothing was sent and nothing changed."
        case let .refused(problem): return problem
        case let .ownerThroughCEO(ceo): return "Only the CEO writes to your user unprompted. Tell \(ceo): cmux tell \"\(ceo)\" \"<text>\"."
        case let .mayNotHire(reason): return reason
        case let .modelNotAllowed(rank, allowed):
            return allowed.isEmpty
                ? "Not hired. No model is set for a \(rank.title) on this Mac."
                : "Not hired. A \(rank.title) runs one of: \(allowed.joined(separator: "; ")). Ask again with --model and --effort from that list."
        case let .modelNotInstalled(model): return "Not hired. The model \"\(model)\" is not installed on this Mac, and no other is used in its place."
        case let .alreadyLeft(name): return "\(name) has left the team."
        case let .alreadyHired(name): return "\(name) is already in the team: this hire was done."
        case let .outOfLine(recipient, writeTo):
            guard let first = writeTo.first else { return "You do not write to \(recipient)." }
            return "You do not write to \(recipient). Write to \(SessionLinkHiringRights.list(writeTo, last: "or")) instead: cmux tell \"\(first)\" \"<text>\"."
        }
    }
}

extension SessionLinkError {
    /// What a member is told when it tries to let go a session the person linked themselves:
    /// such a session is the person's alone to remove, and an agent, the CEO included, lets
    /// only hires go. It is no case of its own, so every place that lists the cases stays as
    /// it is: ``mayNotHire(_:)`` carries it, whose explanation is the sentence itself.
    public static let removedByOwnerOnly = SessionLinkError.mayNotHire("Only your user removes a session they linked.")
}
