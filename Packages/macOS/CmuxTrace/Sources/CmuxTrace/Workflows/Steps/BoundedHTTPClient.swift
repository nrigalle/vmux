import Foundation

/// Sends a workflow's HTTP request with request and response bodies limited to ``maxBytes``.
struct BoundedHTTPClient: Sendable {
    static let maxBytes = 5 << 20

    let session: URLSession

    func send(method: HTTPBlock.Method, url: String, headers: [HTTPBlock.Header], body: String?) async throws -> WorkflowHTTPResult {
        guard let target = URL(string: url), let scheme = target.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw WorkflowStepError(reason: "HTTP URL \"\(url)\" is not a valid http or https address.")
        }
        var request = URLRequest(url: target)
        request.httpMethod = method.rawValue
        for header in headers {
            request.setValue(header.value, forHTTPHeaderField: header.name)
        }
        if method != .get, let body {
            let data = Data(body.utf8)
            guard data.count <= Self.maxBytes else {
                throw WorkflowStepError(reason: "HTTP request body is larger than 5 MiB.")
            }
            request.httpBody = data
        }

        let (bytes, response) = try await session.bytes(for: request)
        if response.expectedContentLength > Int64(Self.maxBytes) {
            throw WorkflowStepError(reason: "HTTP response is larger than 5 MiB.")
        }
        var received = Data()
        for try await byte in bytes {
            received.append(byte)
            if received.count > Self.maxBytes {
                throw WorkflowStepError(reason: "HTTP response is larger than 5 MiB.")
            }
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return WorkflowHTTPResult(status: status, body: String(decoding: received, as: UTF8.self))
    }
}
