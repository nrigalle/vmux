/// Pauses the run until a person approves it.
public struct ApprovalBlock: Sendable, Hashable {
    /// Message shown when a message interpolates to nothing.
    public static let defaultMessage = "Waiting for approval to continue."

    /// Block id, unique in the workflow.
    public var id: String
    /// Display name.
    public var name: String
    /// What to review, interpolated with bare variables.
    public var message: String

    /// Creates an approval step.
    /// - Parameters:
    ///   - id: Block id.
    ///   - name: Display name.
    ///   - message: Message.
    public init(id: String, name: String, message: String) {
        self.id = id
        self.name = name
        self.message = message
    }
}
