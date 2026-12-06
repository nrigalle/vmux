public import Foundation

/// A team's short project name (wave L, L3, 7 Oct: session names start with the
/// project name, as in "<project>_CEO", so they never conflict). Provider session titles and tab titles are
/// "<project>_<member>"; routing names ("CEO", "CTO") stay as they are. Letters, digits, "-" and
/// "." only: "_" separates the project from the member, so a project never holds one.
public enum SessionLinkProjectName {
    /// Longest project name, in characters.
    public static let maxLength = 24
    /// The name given when a workspace's title leaves nothing.
    static let fallback = "Team"

    /// Whether a character may stand in a project name.
    private static func isAllowed(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "-" || character == "."
    }

    /// Whether two project names would be told apart by nobody: the same ignoring case and accents.
    static func isSame(_ one: String, _ other: String) -> Bool {
        one.compare(other, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    /// A name made from a workspace's title: every run of other characters becomes one "-",
    /// cut to ``maxLength``, then made unique among `taken` case-insensitively ("Lab", "Lab-2"...).
    public static func suggested(from workspaceName: String, taken: [String]) -> String {
        var base = ""
        for character in workspaceName {
            if isAllowed(character), character != "-" {
                base.append(character)
            } else if !base.isEmpty, base.last != "-" {
                base.append("-")
            }
        }
        while base.hasSuffix("-") || base.hasSuffix(".") { base.removeLast() }
        if base.isEmpty { base = fallback }
        base = String(base.prefix(maxLength))
        var candidate = base
        var number = 2
        while taken.contains(where: { isSame($0, candidate) }) {
            let suffix = "-\(number)"
            candidate = String(base.prefix(maxLength - suffix.count)) + suffix
            number += 1
        }
        return candidate
    }

    /// The title of a member's session in a project: "<project>_<member>".
    public static func title(project: String, member: String) -> String {
        "\(project)_\(member)"
    }

    /// Whether `title` already is the title for that project and member: a rename that finds
    /// it so does nothing, and nothing is ever prepended twice.
    public static func isTitle(_ title: String, project: String, member: String) -> Bool {
        title == Self.title(project: project, member: member)
    }
}

extension SessionLink {
    /// The title of a member's provider session and terminal tab: "<project>_<member>", the
    /// member's name alone while the team has no project name.
    public func sessionTitle(of member: SessionLinkMember) -> String {
        projectName.map { SessionLinkProjectName.title(project: $0, member: member.name) } ?? member.name
    }
}
