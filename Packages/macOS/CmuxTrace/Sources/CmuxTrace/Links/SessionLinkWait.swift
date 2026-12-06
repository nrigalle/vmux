/// Why a message waiting for a member is not typed now, or (``atQuestion``) what its agent waits
/// on: facts the app observes about its terminal and cmux's hooks, never its screen.
public enum SessionLinkWait: Sendable, Hashable {
    case notRunning
    case asleep
    /// Its agent has a question or an approval open in its terminal, as cmux's hooks reported it,
    /// and nothing since shows it went on. Typing then would answer the dialog or be lost in it.
    case atQuestion

    /// Whether the wait ends only when someone acts in the terminal: a dialog is theirs to answer.
    public var needsPerson: Bool { self == .atQuestion }
}
