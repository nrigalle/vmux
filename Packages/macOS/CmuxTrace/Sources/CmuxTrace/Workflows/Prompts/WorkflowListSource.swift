/// Where a map or pool block reads its items from, decided from its `listVar`.
///
/// Map and pool resolve their lists the same way: a value containing `${` is a template, a name of a
/// run variable is that variable, anything else is a file path relative to the run folder. Reading
/// the file is the engine's job; ``items(from:)`` then splits the text.
public enum WorkflowListSource: Sendable, Hashable {
    /// Most items a map or pool block accepts.
    public static let maxItems = 500

    /// The list text is `template` interpolated with bare variables.
    case template(String)
    /// The list text is this variable's value.
    case variable(String)
    /// The list text is the content of this file inside the run folder.
    case workspaceFile(path: String)

    /// Why a list cannot be used, with the sentence shown to the user.
    public struct TooManyItems: Error, Sendable, Hashable {
        /// Number of items received.
        public let count: Int

        /// Sentence shown to the user.
        public var message: String {
            "This block received \(count) items, above the safe limit of \(WorkflowListSource.maxItems). Split the list into smaller runs."
        }
    }

    /// Where `listVar` points, given the run's variables.
    public init(listVar: String, variables: [String: String]) {
        if listVar.contains("${") {
            self = .template(listVar)
        } else if variables[listVar] != nil {
            self = .variable(listVar)
        } else {
            self = .workspaceFile(path: listVar)
        }
    }

    /// The items of list `text`: one per line, trimmed, blank lines dropped.
    /// - Throws: ``TooManyItems`` above ``maxItems``, before any session starts.
    public static func items(from text: String) throws -> [String] {
        let items = text.javaScriptLines.map(\.javaScriptTrimmed).filter { !$0.isEmpty }
        guard items.count <= maxItems else { throw TooManyItems(count: items.count) }
        return items
    }
}
