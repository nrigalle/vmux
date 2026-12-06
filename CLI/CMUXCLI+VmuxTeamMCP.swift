import CMUXAgentLaunch
import Foundation

// MARK: - `cmux team mcp` (DESIGN.md §1 MCP server, §4 unit 6)
// Placeholder written by unit 1 (team store) so this unit never edits a shared file: the
// dispatch line in CMUXCLI+VmuxTeamCommands.swift and the project entry already point here.

extension CMUXCLI {
    /// `cmux team mcp`: the team's stdio MCP server (seven team_* tools). Unit 6.
    func runVmuxTeamMCP(args: [String], files: VmuxTeamFiles, client: SocketClient) throws {
        Self.vmuxTeamNotBuilt("mcp", unit: 6)
    }
}
