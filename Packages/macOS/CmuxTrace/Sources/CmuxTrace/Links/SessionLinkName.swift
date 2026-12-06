/// The rules a member's name follows, the same wherever a name is made or received: the link
/// window, names taken from tab titles, and calls on the app's socket.
///
/// A name is typed by other agents inside a quoted shell argument (`cmux tell "Lead" "…"`), so
/// it holds only characters that are safe there, and it never collides with the words the
/// command reserves.
public enum SessionLinkName {
    /// Longest name, in characters.
    public static let maxLength = 40
    /// Names the command keeps for itself, compared ignoring case and runs of spaces: every
    /// member, the app, and the person. "From cmux #<id>:" marks the app's notices and
    /// "From your user #<id>:" the person's own messages, so no member may type as either.
    public static let reserved: Set<String> = ["all", "cmux", "your user"]
    /// Punctuation a name may hold besides letters, digits and spaces.
    public static let allowedPunctuation: Set<Character> = ["-", "_", ".", ":"]

    /// Why a name cannot be used.
    public enum Problem: Sendable, Hashable {
        case empty
        case tooLong
        /// One of ``reserved``.
        case reserved
        /// It starts with a hyphen, which the command would read as an option.
        case leadingHyphen
        /// It holds a character outside letters, digits, spaces and ``allowedPunctuation``.
        case unsupportedCharacter(Character)
    }

    /// The first problem of a name, nil when it can be used. Outer spaces do not count.
    public static func problem(in name: String) -> Problem? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .empty }
        if trimmed.count > maxLength { return .tooLong }
        if isReserved(trimmed) { return .reserved }
        if trimmed.hasPrefix("-") { return .leadingHyphen }
        if let bad = trimmed.first(where: { !isAllowed($0) }) { return .unsupportedCharacter(bad) }
        return nil
    }

    /// A usable name made from any title: unsupported characters become spaces, runs of spaces
    /// become one, leading hyphens go, and it is cut at a word when too long. A title with
    /// nothing usable, or a reserved word, gives `fallback`.
    /// - Parameters:
    ///   - title: A tab title, a session name, anything a person or an agent wrote.
    ///   - limit: Longest result, in characters; lower than ``maxLength`` leaves room for a number.
    ///   - fallback: The name when nothing of the title can be kept.
    public static func cleaned(_ title: String, limit: Int = maxLength, fallback: String = "Session") -> String {
        let kept = String(title.map { isAllowed($0) ? $0 : " " })
        var words = kept.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        while let first = words.first, first.allSatisfy({ $0 == "-" }) { words.removeFirst() }
        if let first = words.first, first.hasPrefix("-") { words[0] = String(first.drop(while: { $0 == "-" })) }
        var name = ""
        for word in words {
            let next = name.isEmpty ? word : name + " " + word
            if next.count > limit { break }
            name = next
        }
        // A single word longer than the limit is cut inside the word.
        if name.isEmpty, let first = words.first { name = String(first.prefix(limit)) }
        return name.isEmpty || isReserved(name) ? fallback : name
    }

    /// Whether a name is one of ``reserved``, ignoring case and runs of spaces ("Your  User").
    static func isReserved(_ name: String) -> Bool {
        reserved.contains(name.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " "))
    }

    private static func isAllowed(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == " " || allowedPunctuation.contains(character)
    }
}
