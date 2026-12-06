import CMUXAgentLaunch
import Foundation

// MARK: - `cmux team hook context|keep` (DESIGN.md §1 wrapper hooks, §4 unit 4)
// Placeholder written by unit 1 (team store) so this unit never edits a shared file: the
// dispatch line in CMUXCLI+VmuxTeamCommands.swift and the project entry already point here.

extension CMUXCLI {
    /// A team hook entry: never fails its caller, prints `{}` until unit 4 fills it.
    func runVmuxTeamHook(words: [String], args: [String]) {
        print("{}")
        fflush(stdout)
    }
}
