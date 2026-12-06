/// Why a workflow or run could not be stored.
public enum WorkflowStoreError: Error, Sendable, Hashable {
    /// The id could escape the store's folder or is not a valid file name.
    case unsafeIdentifier(String)
}
