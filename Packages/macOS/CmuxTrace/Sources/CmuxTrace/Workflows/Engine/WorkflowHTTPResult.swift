/// What an HTTP request returned.
public struct WorkflowHTTPResult: Sendable, Hashable {
    /// HTTP status code.
    public let status: Int
    /// Response body decoded as UTF-8.
    public let body: String

    /// Creates a result.
    public init(status: Int, body: String) {
        self.status = status
        self.body = body
    }
}
