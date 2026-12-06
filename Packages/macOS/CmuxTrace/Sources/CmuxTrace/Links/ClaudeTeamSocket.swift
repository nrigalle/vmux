import Darwin
public import Foundation

/// Makes bounded, single-use requests to a launch-registered transport without retrying input.
public actor ClaudeTeamSocket: CodexTeamRPC {
    private let endpoint: URL

    /// Uses only the endpoint supplied by the owning seat launch.
    public init(endpoint: URL) { self.endpoint = endpoint }

    /// Sends one JSON line and returns its response; a connection cut never retries a request.
    public func request(method: String, params: Data) async throws -> Data {
        var request = try JSONSerialization.jsonObject(with: params) as? [String: Any] ?? [:]
        request["method"] = method
        let bytes = Array(endpoint.path.utf8) + [0]
        var address = sockaddr_un()
        guard endpoint.isFileURL, bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw CocoaError(.fileReadInvalidFileName) }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw CocoaError(.fileReadUnknown) }
        defer { Darwin.close(descriptor) }
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        var noSignal: Int32 = 1
        guard setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout.size(ofValue: noSignal))) == 0,
              setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout))) == 0,
              setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout))) == 0 else { throw CocoaError(.fileReadUnknown) }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else { throw CocoaError(.fileReadUnknown) }
        var input = try JSONSerialization.data(withJSONObject: request)
        input.append(10)
        try input.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.write(descriptor, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                guard count > 0 else { throw CocoaError(.fileWriteUnknown) }
                offset += count
            }
        }
        var output = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while output.last != 10 {
            let count = Darwin.read(descriptor, &chunk, chunk.count)
            guard count > 0, output.count + count <= 1_048_576 else { throw CocoaError(.fileReadUnknown) }
            output.append(contentsOf: chunk.prefix(count))
        }
        guard let result = try JSONSerialization.jsonObject(with: output) as? [String: Any], result["error"] == nil else { throw CocoaError(.fileReadCorruptFile) }
        return output
    }
}
