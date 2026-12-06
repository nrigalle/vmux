/// An HTTP request; the response body is its output and a status of 400 or more fails the block.
public struct HTTPBlock: Sendable, Hashable {
    /// Request method.
    public enum Method: String, Sendable, Hashable, CaseIterable {
        case get = "GET"
        case post = "POST"
        case put = "PUT"
        case patch = "PATCH"
        case delete = "DELETE"
    }

    /// One request header; names and values are interpolated strictly.
    public struct Header: Sendable, Hashable {
        /// Header name.
        public var name: String
        /// Header value.
        public var value: String

        /// Creates a header.
        public init(name: String, value: String) {
            self.name = name
            self.value = value
        }
    }

    /// Block id, unique in the workflow.
    public var id: String
    /// Display name.
    public var name: String
    /// Request method.
    public var method: Method
    /// Target URL, interpolated strictly.
    public var url: String
    /// Headers in order; a repeated name keeps the last value.
    public var headers: [Header]
    /// Request body, nil for none; never sent with GET.
    public var body: String?
    /// Variable receiving the response body, or nil.
    public var outputVar: String?

    /// Creates an HTTP block.
    /// - Parameters:
    ///   - id: Block id.
    ///   - name: Display name.
    ///   - method: Method.
    ///   - url: URL.
    ///   - headers: Headers.
    ///   - body: Body.
    ///   - outputVar: Output variable.
    public init(id: String, name: String, method: Method, url: String, headers: [Header], body: String?, outputVar: String?) {
        self.id = id
        self.name = name
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
        self.outputVar = outputVar
    }
}
