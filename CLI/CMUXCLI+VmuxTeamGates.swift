import CMUXAgentLaunch
import Foundation

// MARK: - `cmux team report|floors` (DESIGN.md §3 G1-G2, §4 unit 3: gates)
// Placeholder written by unit 1 (team store) so this unit never edits a shared file: the
// dispatch line in CMUXCLI+VmuxTeamCommands.swift and the project entry already point here.

extension CMUXCLI {
    /// `cmux team report`: stages the caller's unit with its REPORT.md as proof (gate G1). Unit 3.
    func runVmuxTeamReport(words: [String], args: [String], files: VmuxTeamFiles, client: SocketClient) throws {
        Self.vmuxTeamNotBuilt("report", unit: 3)
    }

    /// `cmux team floors`: whether a build or a new seat may start (disk and memory floors). Until
    /// unit 3 owns it, the open gate as round 2 has it: `FLOORS pass`, else the refusal, exit 2.
    func runVmuxTeamFloors(args: [String], files: VmuxTeamFiles) throws {
        if let why = Self.vmuxTeamOpenGate(files: files) { Self.vmuxTeamRefuse("floors: \(why)") }
        print("FLOORS pass")
    }
}
