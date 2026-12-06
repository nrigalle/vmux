import CMUXAgentLaunch
import Foundation

// MARK: - `cmux team ask` (DESIGN.md §4, unit 2: orders on the app's message journal)
// Placeholder written by unit 1 (team store) so this unit never edits a shared file: the
// dispatch line in CMUXCLI+VmuxTeamCommands.swift and the project entry already point here.

extension CMUXCLI {
    /// `cmux team ask "<question, options, your pick>"`: a question to the caller's parent. Unit 2.
    func runVmuxTeamAsk(words: [String], args: [String], files: VmuxTeamFiles, client: SocketClient) throws {
        Self.vmuxTeamNotBuilt("ask", unit: 2)
    }
}
