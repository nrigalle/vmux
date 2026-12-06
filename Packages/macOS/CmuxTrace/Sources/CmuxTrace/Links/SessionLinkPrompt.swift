public import Foundation

/// Fact-only launch briefs and plain sender envelopes; role rules arrive through hooks.
public struct SessionLinkPrompt: Sendable {
    public static let appSender = "cmux"
    /// The one-line reminder of the team's research method. Every team message a member receives
    /// ends with it, so does the worker's stop reminder, and vmux-team carries it word for word.
    public static let proofReminder = "Prove every fact you share. Show the check, or mark it as a guess or an unknown. No time estimates."
    public let workspaceName: String
    public let teamFoldersRoot: String?
    public let skills: TeamRoleSkills

    /// Supplies facts and provider skill paths without copying rules into a prompt.
    public init(workspaceName: String, teamFoldersRoot: String? = nil, home: URL = TeamRoleSkills.defaultHome) {
        self.workspaceName = workspaceName
        self.teamFoldersRoot = teamFoldersRoot
        skills = TeamRoleSkills(home: home)
    }

    /// Returns the team's existing shared folder.
    public static func teamFolder(root: String, linkID: UUID) -> String {
        (root as NSString).appendingPathComponent(linkID.uuidString)
    }

    /// Opens app and member messages without exposing internal identities.
    static func envelope(sender: String, reference: String) -> String { "From \(sender):" }

    /// Names only the member, fixed role, reporting line, roster, folder, skills and assignment.
    public func introduction(for member: SessionLinkMember, in link: SessionLink, reference: String, task: String = "") -> String {
        let role = link.level(of: member)
        let supervisor = link.reportsTo(member).flatMap { link.member(inPanel: $0)?.name } ?? "your user"
        let teammates = link.currentMembers.filter { $0.panelID != member.panelID }.map { "\($0.name) (\(link.level(of: $0).title))" }
        // The reference is the introduction's delivery id, shown in its envelope like any message's.
        var lines = ["From cmux #\(reference): Your name is \(member.name). Your role is \(role.title).", "You report to \(supervisor)."]
        if !member.role.isEmpty { lines.append("Your assignment: \(member.role)") }
        if !teammates.isEmpty { lines.append("Teammates: \(teammates.joined(separator: ", ")).") }
        if let root = teamFoldersRoot { lines.append("Team folder: \(Self.teamFolder(root: root, linkID: link.id))") }
        lines.append("Read \(role.skillName) and vmux-team (files: \(skills.path(role.skillName, provider: member.provider).path), \(skills.path("vmux-team", provider: member.provider).path)).")
        // A seated CEO receives the person's assignment separately as human input.
        // Every other member starts from the brief a teammate gives it.
        let brief = member.panelID == link.ceo && !link.briefGoesToCEOAsOwnerMessage ? link.brief : ""
        let assignment = task.isEmpty ? brief : task
        if !assignment.isEmpty { lines.append("Assignment:\n\(assignment)") }
        return lines.joined(separator: "\n\n")
    }

    /// Gives an existing team member one bounded upgrade instruction.
    public func replacement(for member: SessionLinkMember, in link: SessionLink) -> String {
        let name = link.level(of: member).skillName
        return "From cmux: The team rules were replaced. Read your role now: \(name) and vmux-team (files: \(skills.path(name, provider: member.provider).path), \(skills.path("vmux-team", provider: member.provider).path)). Commands that no longer exist: cmux draft."
    }

    /// Wraps a plain message with its actual sender, its delivery id and optional other
    /// recipients: `From <sender> #<id>: …`, then ``proofReminder`` on its own paragraph. The id
    /// is the message's own (12 lowercase hex, one per recipient), so a reader can refer to it;
    /// it proves nothing by itself. App texts (`From cmux`) never come through here.
    public func delivery(of message: SessionLinkMessage, from sender: String, alsoTo others: [String] = [], isBroadcast: Bool = false) -> String {
        let opening = message.isFromOwner ? "From your user #\(message.id):" : "From \(sender) #\(message.id):"
        let audience = isBroadcast ? "[all] " : others.isEmpty ? "" : "[also to \(others.joined(separator: ", "))] "
        return "\(opening) \(audience)\(message.text)\n\n\(Self.proofReminder)"
    }
}
