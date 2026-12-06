import Foundation

// Team commands, round 3 (6 Dec 2026): which pane a team command runs in. TEAM-REVIEW's round 2
// found that the app's tree names no terminal for a respawned pane (12 of 18 live panes), so a
// lead proven only by its terminal could never close its own helper. The pane is now told by
// the environment of the processes above the command, as `ForegroundAgentScan` tells panes:
// Vmux gives every process it starts in a pane `CMUX_SURFACE_ID`, respawned panes included.
// The terminal stays a cross-check, and the only proof when no process above names a pane.

/// Decides the pane a team command runs in, from the processes above it and the app's tree. Pure.
public enum VmuxTeamCallerProof {
    /// One process above the command.
    public struct Ancestor: Equatable, Sendable {
        public var pid: Int32
        /// `CMUX_SURFACE_ID` from the process's own environment; nil when absent or unreadable
        /// (macOS hides the environment of system binaries: a pane's `login` and shells).
        public var surface: String?
        /// Its controlling terminal (`ttys012`); nil when it has none.
        public var terminal: String?

        /// Creates an ancestor from explicit values.
        public init(pid: Int32, surface: String?, terminal: String?) {
            self.pid = pid
            self.surface = surface.flatMap { $0.isEmpty ? nil : $0 }
            self.terminal = terminal.flatMap { $0.isEmpty ? nil : $0 }
        }
    }

    /// One terminal pane of the app's tree.
    public struct Pane: Equatable, Sendable {
        public var surface: String
        public var title: String
        /// Its terminal name (`ttys012`); empty when the tree gives none (a respawned pane).
        public var tty: String

        /// Creates a pane from explicit values.
        public init(surface: String, title: String, tty: String) {
            self.surface = surface
            self.title = title
            self.tty = tty
        }
    }

    /// What the processes and the tree prove.
    public enum Proof: Equatable, Sendable {
        /// The command runs in this pane (its id as the tree spells it).
        case pane(String)
        /// Nothing proves a pane; the reason is for a refusal that needs one.
        case unproven(String)
        /// What is seen contradicts itself: the command is refused with this reason.
        case refused(String)
    }

    /// The pane a command runs in.
    /// - Parameters:
    ///   - ancestors: The processes from the command's parent up, in order, ending at the app or
    ///     at the first process without a parent. The command's own environment is never a
    ///     proof: anyone can set it on the command line.
    ///   - app: The app's pid (the peer of its socket); nil when unknown.
    ///   - terminal: The controlling terminal of the nearest process from the command up.
    ///   - panes: The app's tree.
    /// - Returns:
    ///   - By environment: the topmost process under the app that names a pane decides (the
    ///     agent; the shells and `login` between are unreadable). A process started below it
    ///     with another id cannot override it, and a chain that does not reach the app (a
    ///     process detached from its pane) proves nothing this way.
    ///   - Cross-check: when that process has a terminal and the tree names another one for
    ///     the pane, the command is refused.
    ///   - Else by terminal, only when exactly one pane names it: two panes on one terminal
    ///     (round 1 live, ttys019) are refused by name, never the first one taken.
    /// O(ancestors + panes).
    public static func pane(ancestors: [Ancestor], app: Int32?, terminal: String?, panes: [Pane]) -> Proof {
        let underApp = app.flatMap { app in ancestors.firstIndex { $0.pid == app }.map { ancestors[..<$0] } }
        var notShown = ""
        if let agent = underApp?.last(where: { $0.surface != nil }), let named = agent.surface {
            if let pane = panes.first(where: { $0.surface.caseInsensitiveCompare(named) == .orderedSame }) {
                if !pane.tty.isEmpty, let seen = agent.terminal, seen != pane.tty {
                    return .refused("process \(agent.pid) above this command names pane \(name(of: pane)), whose terminal is \(pane.tty) in the app's tree, but it runs on \(seen)")
                }
                return .pane(pane.surface)
            }
            notShown = "process \(agent.pid) above this command names pane \(named), which the app does not show; "
        }
        let reach = app == nil ? "the app's process is not known" : underApp == nil ? "this command does not run under the app" : "no process above this command names its pane"
        guard let terminal, !terminal.isEmpty else {
            return .unproven(notShown + reach + ", and it has no terminal")
        }
        let named = panes.filter { $0.tty == terminal }
        switch named.count {
        case 0:
            return .unproven(notShown + reach + ", and no pane has its terminal \(terminal)")
        case 1:
            return .pane(named[0].surface)
        default:
            let names = named.map(name(of:)).joined(separator: ", ")
            return .refused("terminal \(terminal) is named by \(named.count) panes (\(names)) and \(reach): which one runs this command is not proven")
        }
    }

    /// A pane as a refusal names it: its title, else its id.
    static func name(of pane: Pane) -> String {
        pane.title.isEmpty ? pane.surface : pane.title
    }
}
