import Darwin
public import Foundation

/// Prepares one launch-loaded transport and closes its endpoint to all member tools.
public struct ClaudeTeamLaunch: Sendable {
    /// The canonical directory inherited member policies deny connecting to.
    public static var endpointRoot: URL { URL(fileURLWithPath: "/private/tmp/vmux-claude-\(getuid())", isDirectory: true) }

    /// Creates a fresh transport directory, without preserving provider or delivery state.
    /// - Parameters:
    ///   - team: The team whose app-owned seat will register this endpoint.
    ///   - python: The interpreter that runs the streaming bridge.
    /// - Returns: A private socket path; its sibling `plugin` is loaded at launch.
    public static func prepare(team: UUID, python: String) throws -> URL {
        let root = endpointRoot
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let attributes = try FileManager.default.attributesOfItem(atPath: root.path)
        guard let resolved = realpath(root.path, nil) else { throw CocoaError(.fileReadNoSuchFile) }
        defer { free(resolved) }
        guard String(cString: resolved) == root.path,
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              (attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700 else { throw CocoaError(.fileWriteNoPermission) }
        let folder = root.appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let plugin = folder.appendingPathComponent("plugin", isDirectory: true)
        guard let source = Bundle.module.url(forResource: "ClaudeTransport", withExtension: nil) else { throw CocoaError(.fileReadNoSuchFile) }
        try FileManager.default.copyItem(at: source, to: plugin)
        let endpoint = folder.appendingPathComponent("s.sock")
        let config = ["team": team.uuidString, "python": python,
                      "endpoint": endpoint.path, "pipe": folder.appendingPathComponent("events.fifo").path,
                      "bridge": plugin.appendingPathComponent("bridge.py").path]
        try JSONSerialization.data(withJSONObject: config, options: [.sortedKeys]).write(to: plugin.appendingPathComponent("config.json"))
        return endpoint
    }

    /// Denies peer replacement and all outbound connections, including through external aliases.
    /// - Parameter ownEndpoint: Only this provider may create files in its transport directory.
    public static func endpointPolicy(ownEndpoint: URL? = nil) -> String {
        let root = literal(endpointRoot.path)
        let writes = ownEndpoint.map { "(require-all (subpath \(root)) (require-not (subpath \(literal($0.deletingLastPathComponent().path)))))" } ?? "(subpath \(root))"
        let alias = literal("/tmp/" + endpointRoot.lastPathComponent)
        return "(deny network-outbound (remote unix-socket (require-any (subpath \(root)) (subpath \(alias))))) (deny file-write* \(writes)) (deny file-read-metadata (require-all (subpath \(root)) (regex \(literal(".*/s[.]sock$")))))"
    }

    /// Quotes literal paths in the macOS policy language.
    private static func literal(_ value: String) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes]), as: UTF8.self)
    }
}
