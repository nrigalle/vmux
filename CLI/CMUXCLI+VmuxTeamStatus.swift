import CMUXAgentLaunch
import Foundation

// MARK: - `cmux team status` (DESIGN.md §1 sidebar panel, §4 unit 7)
// Placeholder written by unit 1 (team store) so this unit never edits a shared file: the
// dispatch line in CMUXCLI+VmuxTeamCommands.swift and the project entry already point here.

extension CMUXCLI {
    /// `cmux team status [--since] [--json] [--md]`: the board. Until unit 7 fills it, the
    /// install A status of the caller's workspace team, as before.
    func runVmuxTeamStatus(words: [String], args: [String]) {
        print(vmuxTeamStatusText(environment: ProcessInfo.processInfo.environment, teams: VmuxTeamStore.standard()))
    }
}
