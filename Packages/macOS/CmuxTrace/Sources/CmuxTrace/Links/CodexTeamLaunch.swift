import Darwin
public import Foundation

/// Builds one server and its attached human terminal while keeping tool children off peer endpoints.
public struct CodexTeamLaunch: Sendable {
    /// All seat sockets live below one canonical root denied to provider tool processes.
    public static var endpointRoot: URL { URL(fileURLWithPath: "/private/tmp/vmux-codex-\(getuid())", isDirectory: true) }

    /// Creates a fresh endpoint directory; no saved delivery or provider record is kept here.
    public static func prepareEndpoint() throws -> URL {
        let root = endpointRoot
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let attributes = try FileManager.default.attributesOfItem(atPath: root.path)
        guard let resolved = realpath(root.path, nil) else { throw CocoaError(.fileReadNoSuchFile) }
        defer { free(resolved) }
        guard (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              (attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700,
              String(cString: resolved) == root.path else { throw CocoaError(.fileWriteNoPermission) }
        let folder = root.appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return folder.appendingPathComponent("s.sock")
    }

    /// Denies every peer connection and peer endpoint replacement in inherited child processes.
    /// - Parameter ownEndpoint: A server may create its own listener; all peer directories stay unwritable.
    public static func endpointPolicy(ownEndpoint: URL? = nil) -> String {
        let root = literal(endpointRoot.path)
        let writes: String
        if let ownEndpoint {
            writes = "(require-all (subpath \(root)) (require-not (subpath \(literal(ownEndpoint.deletingLastPathComponent().path)))))"
        } else { writes = "(subpath \(root))" }
        let alias = literal("/tmp/" + endpointRoot.lastPathComponent)
        return "(deny network-outbound (remote unix-socket (require-any (subpath \(root)) (subpath \(alias))))) (deny file-write* \(writes)) (deny file-read-metadata (require-all (subpath \(root)) (regex \(literal(".*/s[.]sock$")))))"
    }

    /// Renders a server launch from normalized guard arrays and attaches the TUI without its machine brief.
    /// The existing wrapper injects cmux lifecycle hooks into the server, where turns actually run.
    /// - Parameters:
    ///   - endpoint: The admitted seat's private server socket.
    ///   - profile: The inherited OS policy, or nil when native Codex command sandboxing owns the layer.
    public static func shell(endpoint: URL, profile: String?) -> String {
        let q = ShellQuoter().quote
        let guardCommand = profile.map { "/usr/bin/sandbox-exec -p " + q($0) + " " } ?? ""
        return #"""
        cmux_server=(); cmux_resume=(); cmux_tui=(); cmux_all=("${cmux_args[@]}" "${cmux_options[@]}")
        cmux_index=0
        while [ "$cmux_index" -lt "${#cmux_all[@]}" ]; do
          cmux_arg="${cmux_all[$cmux_index]}"; cmux_index=$((cmux_index + 1))
          case "$cmux_arg" in
            resume)
              [ "$cmux_index" -lt "${#cmux_all[@]}" ] || exit 78
              cmux_resume=(resume "${cmux_all[$cmux_index]}"); cmux_index=$((cmux_index + 1));;
            -c|--config|--enable|--disable)
              [ "$cmux_index" -lt "${#cmux_all[@]}" ] || exit 78
              # Writable roots belong to the server; a remote UI cannot set local roots.
              case "$cmux_arg:${cmux_all[$cmux_index]}" in
                -c:sandbox_workspace_write.*|--config:sandbox_workspace_write.*) ;;
                *) cmux_tui+=("$cmux_arg" "${cmux_all[$cmux_index]}");;
              esac
              cmux_server+=("$cmux_arg" "${cmux_all[$cmux_index]}"); cmux_index=$((cmux_index + 1));;
            --model|-m|--sandbox|-s|--ask-for-approval|-a)
              [ "$cmux_index" -lt "${#cmux_all[@]}" ] || exit 78
              case "$cmux_arg" in --model|-m) cmux_key=model;; --sandbox|-s) cmux_key=sandbox_mode;; *) cmux_key=approval_policy;; esac
              cmux_tui+=("$cmux_arg" "${cmux_all[$cmux_index]}")
              cmux_server+=(-c "$cmux_key=${cmux_all[$cmux_index]}"); cmux_index=$((cmux_index + 1));;
            --dangerously-bypass-approvals-and-sandbox|--yolo)
              cmux_tui+=("$cmux_arg")
              cmux_server+=(-c sandbox_mode="danger-full-access" -c approval_policy="never");;
            --remote|--remote-auth-token-env)
              [ "$cmux_index" -lt "${#cmux_all[@]}" ] || exit 78
              cmux_index=$((cmux_index + 1));;
            --remote=*|--remote-auth-token-env=*) ;;
            --no-alt-screen) cmux_tui+=("$cmux_arg");;
            *) printf '%s\n' \#(q(String(localized: "trace.team.delivery.argument", defaultValue: "Unsupported team server launch argument."))) >&2; exit 78;;
          esac
        done
        cmux_endpoint=\#(q(endpoint.path))
        # The server uses one sandbox layer; the TUI stays outside to reach its own endpoint.
        CMUX_TEAM_CODEX_SERVER=1 \#(guardCommand) "$cmux_tool" "${cmux_server[@]}" app-server --listen "unix://$cmux_endpoint" </dev/null >"${cmux_endpoint%/*}/stdout" 2>"${cmux_endpoint%/*}/stderr" &
        cmux_server_pid=$!
        trap 'kill -TERM "$cmux_server_pid" 2>/dev/null; wait "$cmux_server_pid" 2>/dev/null' EXIT
        trap 'exit 130' INT TERM HUP
        cmux_checks=0
        while [ ! -S "$cmux_endpoint" ]; do
          kill -0 "$cmux_server_pid" 2>/dev/null || exit 78
          cmux_checks=$((cmux_checks + 1)); [ "$cmux_checks" -lt 200 ] || exit 78
          /bin/sleep 0.05
        done
        unset CMUX_TEAM_CODEX_SERVER
        "$cmux_tool" --remote "unix://$cmux_endpoint" "${cmux_resume[@]}" "${cmux_tui[@]}"
        exit $?
        """#
    }

    /// Quotes a resolved path for the macOS policy language.
    private static func literal(_ value: String) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes]), as: UTF8.self)
    }
}
