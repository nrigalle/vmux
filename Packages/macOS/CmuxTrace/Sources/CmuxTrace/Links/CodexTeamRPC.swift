public import Foundation

/// The app-server request boundary; implementations must never answer provider approval requests.
public protocol CodexTeamRPC: Sendable {
    /// Returns one JSON-RPC result, throwing on disconnect or a provider error.
    /// - Parameters:
    ///   - method: The app-server method name.
    ///   - params: A JSON object of method parameters.
    /// - Returns: The result object encoded as JSON.
    func request(method: String, params: Data) async throws -> Data
}
