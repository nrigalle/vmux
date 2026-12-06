public import Foundation

/// The person's login-shell environment, resolved once, for the processes the app starts itself.
///
/// An app opened from the Dock inherits only the system's minimal `PATH`, so `codex`, `node` or a
/// Homebrew `python3` would not be found where a terminal finds them. The shell is asked for its
/// environment the way a terminal starts it (interactive login); when it does not answer within
/// ``resolveTimeout``, the app's own environment is used.
public actor LoginShellEnvironment {
    /// Longest wait for the shell's environment.
    public static let resolveTimeout: Duration = .seconds(10)
    /// Printed before the environment, so text the shell's profile prints is left out.
    private static let marker = "__CMUX_TRACE_ENVIRONMENT__"

    private let shellPath: String
    private let fallback: [String: String]
    private var resolved: [String: String]?

    /// Creates the environment.
    /// - Parameters:
    ///   - shellPath: The person's shell, from `$SHELL`.
    ///   - fallback: The environment used when the shell does not answer.
    public init(shellPath: String, fallback: [String: String]) {
        self.shellPath = shellPath
        self.fallback = fallback
    }

    /// The environment variables, asking the shell on first use.
    public func variables() async -> [String: String] {
        if let resolved { return resolved }
        let environment = await Self.environment(of: shellPath) ?? fallback
        resolved = environment
        return environment
    }

    /// The first executable file called `name` along the environment's `PATH`, nil when none.
    public func executable(named name: String) async -> URL? {
        let path = await variables()["PATH"] ?? ""
        for folder in path.split(separator: ":") {
            let candidate = URL(fileURLWithPath: String(folder), isDirectory: true).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
        }
        return nil
    }

    /// The environment an interactive login shell ends up with, nil when it fails or times out.
    static func environment(of shellPath: String) async -> [String: String]? {
        await Task.detached(priority: .utility) { () -> [String: String]? in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: shellPath)
            process.arguments = ["-i", "-l", "-c", "printf '%s' \(marker); /usr/bin/env -0"]
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            do {
                try process.run()
            } catch {
                return nil
            }
            let processID = process.processIdentifier
            let deadline = Task.detached {
                try? await Task.sleep(for: resolveTimeout)
                kill(processID, SIGKILL)
            }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            deadline.cancel()
            guard process.terminationStatus == 0 else { return nil }
            return parse(data)
        }.value
    }

    /// `KEY=value` pairs separated by NUL after the marker.
    static func parse(_ data: Data) -> [String: String]? {
        guard let text = String(data: data, encoding: .utf8), let start = text.range(of: marker) else { return nil }
        var environment: [String: String] = [:]
        for entry in text[start.upperBound...].split(separator: "\0") {
            guard let equals = entry.firstIndex(of: "="), equals != entry.startIndex else { continue }
            environment[String(entry[..<equals])] = String(entry[entry.index(after: equals)...])
        }
        return environment.isEmpty ? nil : environment
    }
}
