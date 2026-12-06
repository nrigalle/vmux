import CryptoKit
import Darwin
public import Foundation

/// One private Unix WebSocket connection to a seat's app-server, with serialized JSON-RPC calls.
/// Notifications are observed only; provider requests, including approvals, are never answered.
public actor CodexTeamSocket: CodexTeamRPC {
    private let endpoint: URL
    private let event: @Sendable (Data) -> Void
    private var descriptor: Int32 = -1
    private var sequence = 0
    private var initialized = false

    /// Uses an app-created endpoint; callers bind its provider thread separately.
    public init(endpoint: URL, event: @escaping @Sendable (Data) -> Void = { _ in }) {
        self.endpoint = endpoint
        self.event = event
    }

    deinit { if descriptor >= 0 { Darwin.close(descriptor) } }

    /// Sends one request without retries, retaining the connection until a protocol failure.
    public func request(method: String, params: Data) async throws -> Data {
        do {
            if descriptor < 0 { try connect() }
            if !initialized {
                _ = try call("initialize", ["clientInfo": ["name": "vmux_team_delivery", "version": "1"],
                    "capabilities": ["experimentalApi": true]])
                try send(["method": "initialized", "params": [:]])
                initialized = true
            }
            guard let object = try JSONSerialization.jsonObject(with: params) as? [String: Any] else { throw Failure.protocolError }
            return try JSONSerialization.data(withJSONObject: call(method, object), options: [.fragmentsAllowed])
        } catch {
            if descriptor >= 0 { Darwin.close(descriptor) }
            descriptor = -1
            initialized = false
            throw error
        }
    }

    /// Closes this client only; server and terminal lifecycle belong to the app's launch path.
    public func close() {
        if descriptor >= 0 { Darwin.close(descriptor) }
        descriptor = -1
        initialized = false
    }

    /// Connects and validates the WebSocket upgrade on an absolute, bounded Unix path.
    private func connect() throws {
        let bytes = Array(endpoint.path.utf8) + [0]
        var address = sockaddr_un()
        guard endpoint.isFileURL, bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw Failure.endpoint }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw Failure.disconnected }
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        var noSignal: Int32 = 1
        guard setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout.size(ofValue: noSignal))) == 0,
              setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout))) == 0,
              setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout))) == 0 else { throw Failure.disconnected }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else { throw Failure.disconnected }
        let key = Data((0..<16).map { _ in UInt8.random(in: 0...255) }).base64EncodedString()
        let header = "GET / HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: \(key)\r\nSec-WebSocket-Version: 13\r\n\r\n"
        try write(Data(header.utf8))
        var response = Data()
        while !response.suffix(4).elementsEqual([13, 10, 13, 10]) {
            response.append(try read(1))
            if response.count > 16_384 { throw Failure.protocolError }
        }
        let expected = Data(Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
        let lines = String(decoding: response, as: UTF8.self).components(separatedBy: "\r\n")
        guard lines.first?.contains(" 101 ") == true,
              lines.contains(where: { $0.lowercased().hasPrefix("sec-websocket-accept:") && $0.split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces) == expected })
        else { throw Failure.protocolError }
    }

    /// Waits for the matching result and never mistakes a provider request for its response.
    private func call(_ method: String, _ params: [String: Any]) throws -> Any {
        sequence += 1
        let id = sequence
        try send(["id": id, "method": method, "params": params])
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            let message = try receive()
            if let method = message["method"] as? String,
               method == "turn/started" || method == "turn/completed" || method == "thread/status/changed" {
                event(try JSONSerialization.data(withJSONObject: message))
            }
            guard message["method"] == nil, message["id"] as? Int == id else { continue }
            if message["error"] != nil { throw Failure.provider }
            guard let result = message["result"] else { throw Failure.protocolError }
            return result
        }
        throw Failure.disconnected
    }

    /// Masks every client frame and handles short writes without resending a request.
    private func send(_ object: [String: Any]) throws {
        try frame(opcode: 1, payload: JSONSerialization.data(withJSONObject: object))
    }

    /// Writes a bounded text or control frame as required by the WebSocket protocol.
    private func frame(opcode: UInt8, payload: Data) throws {
        guard payload.count <= 32 * 1_024 * 1_024 else { throw Failure.protocolError }
        var bytes = Data([0x80 | opcode])
        if payload.count < 126 { bytes.append(0x80 | UInt8(payload.count)) }
        else if payload.count <= 65_535 {
            bytes.append(0x80 | 126)
            bytes.append(UInt8(payload.count >> 8)); bytes.append(UInt8(payload.count & 255))
        } else {
            bytes.append(0x80 | 127)
            for shift in stride(from: 56, through: 0, by: -8) { bytes.append(UInt8((UInt64(payload.count) >> shift) & 255)) }
        }
        let mask = (0..<4).map { _ in UInt8.random(in: 0...255) }
        bytes.append(contentsOf: mask)
        bytes.append(contentsOf: payload.enumerated().map { $0.element ^ mask[$0.offset % 4] })
        try write(bytes)
    }

    /// Reads fragmented text messages and replies only to transport-level pings.
    private func receive() throws -> [String: Any] {
        var payload = Data()
        var started = false
        while true {
            let header = [UInt8](try read(2))
            let opcode = header[0] & 15
            guard header[0] & 0x70 == 0, header[1] & 0x80 == 0 else { throw Failure.protocolError }
            var length = UInt64(header[1] & 127)
            if length == 126 { length = try read(2).reduce(0) { ($0 << 8) | UInt64($1) } }
            else if length == 127 { length = try read(8).reduce(0) { ($0 << 8) | UInt64($1) } }
            guard length <= 32 * 1_024 * 1_024, UInt64(payload.count) + length <= 32 * 1_024 * 1_024 else { throw Failure.protocolError }
            let chunk = try read(Int(length))
            if opcode == 8 { throw Failure.disconnected }
            if opcode == 9 { try frame(opcode: 10, payload: chunk); continue }
            if opcode == 10 { continue }
            guard (opcode == 1 && !started) || (opcode == 0 && started) else { throw Failure.protocolError }
            started = true
            payload.append(chunk)
            if header[0] & 0x80 != 0 {
                guard let object = try JSONSerialization.jsonObject(with: payload) as? [String: Any] else { throw Failure.protocolError }
                return object
            }
        }
    }

    /// Reads exactly the requested bytes or fails without assuming partial input was absent.
    private func read(_ count: Int) throws -> Data {
        var result = Data(count: count)
        var offset = 0
        while offset < count {
            let received = result.withUnsafeMutableBytes { Darwin.recv(descriptor, $0.baseAddress!.advanced(by: offset), count - offset, 0) }
            if received < 0 && errno == EINTR { continue }
            guard received > 0 else { throw Failure.disconnected }
            offset += received
        }
        return result
    }

    /// Writes all bytes, treating a broken stream as an unknown outcome rather than retrying RPC.
    private func write(_ data: Data) throws {
        var offset = 0
        while offset < data.count {
            let sent = data.withUnsafeBytes { Darwin.send(descriptor, $0.baseAddress!.advanced(by: offset), data.count - offset, 0) }
            if sent < 0 && errno == EINTR { continue }
            guard sent > 0 else { throw Failure.disconnected }
            offset += sent
        }
    }

    private enum Failure: Error { case endpoint, protocolError, disconnected, provider }
}
