import CMUXAgentLaunch
import Foundation

// MARK: - `cmux team ack|adopt|revive` (DESIGN.md §1 notifier and lead gone, §4 unit 5)
// Placeholder written by unit 1 (team store) so this unit never edits a shared file: the
// dispatch line in CMUXCLI+VmuxTeamCommands.swift and the project entry already point here.

extension CMUXCLI {
    /// `cmux team ack <key>`: answers a digest line so its wakes stop (gate G5). Unit 5.
    func runVmuxTeamAck(words: [String], args: [String], files: VmuxTeamFiles, client: SocketClient) throws {
        Self.vmuxTeamNotBuilt("ack", unit: 5)
    }

    /// `cmux team adopt`: another agent pane takes the seats of a lead that is gone. Unit 5.
    func runVmuxTeamAdopt(words: [String], args: [String], files: VmuxTeamFiles, client: SocketClient) throws {
        Self.vmuxTeamNotBuilt("adopt", unit: 5)
    }

    /// `cmux team revive <SEAT>`: reopens a gone seat on its unit. Unit 5.
    func runVmuxTeamRevive(words: [String], args: [String], files: VmuxTeamFiles, client: SocketClient) throws {
        Self.vmuxTeamNotBuilt("revive", unit: 5)
    }
}
