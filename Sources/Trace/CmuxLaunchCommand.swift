import Foundation

/// Renders an immediate agent launch typed into a terminal; long commands go through one
/// self-deleting script so the typed line stays below the terminal's input limit.
struct CmuxLaunchCommand {
    /// Exports explicit launch variables; names that are not shell variables are skipped.
    static func exports(_ environment: [String: String]) -> String {
        environment.keys.sorted().filter(isVariableName)
            .map { "export \($0)=\(quoted(environment[$0] ?? "")); " }.joined()
    }

    /// Runs a complete prompt file as the agent's last argument exactly once (the file is
    /// removed before the agent starts).
    static func posixCommand(agent words: [String], promptFile: String, environment: [String: String] = [:]) -> String {
        exports(environment) + "cmux_brief=$(/bin/cat " + quoted(promptFile) + ") || exit; /bin/rm -f -- " + quoted(promptFile) + "; exec " + words.joined(separator: " ") + " -- \"$cmux_brief\""
    }

    /// Writes a launch script in `directory`, or beside the prompt; the script removes itself.
    static func scriptCommand(promptFile: String, posixCommand: String, directory: URL? = nil) -> String? {
        let script = directory?.appendingPathComponent("launch-" + UUID().uuidString + ".sh").path ?? promptFile + ".sh"
        guard (try? Data(("/bin/rm -f -- \"$0\"; " + posixCommand + "\n").utf8).write(to: URL(fileURLWithPath: script), options: .atomic)) != nil else { return nil }
        return "/bin/sh " + quoted(script)
    }

    /// Keeps launch input below the terminal's line limit (900 UTF-8 bytes).
    static func shortTyped(_ posix: String, directory: URL? = nil) -> String {
        guard posix.utf8.count > 900 else { return posix }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("cmux-command-" + UUID().uuidString).path
        return scriptCommand(promptFile: file, posixCommand: posix, directory: directory) ?? posix
    }

    /// Accepts shell variable names containing ASCII letters, digits and underscores.
    static func isVariableName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, first == "_" || (first.isASCII && CharacterSet.letters.contains(first)) else { return false }
        return name.unicodeScalars.allSatisfy { $0 == "_" || ($0.isASCII && CharacterSet.alphanumerics.contains($0)) }
    }

    /// Quotes one literal shell argument.
    static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}
