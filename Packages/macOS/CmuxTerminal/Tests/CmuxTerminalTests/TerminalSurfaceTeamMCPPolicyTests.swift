import Foundation
import Testing
@testable import CmuxTerminal

/// The `team.mcp` export (DESIGN.md §1 MCP server, unit 6): every new terminal gets
/// `CMUX_TEAM_MCP`, which the agent wrappers read to attach `cmux team mcp`. Counter-examples:
/// a policy with no mode (the wrappers then attach nothing, the tools are never on by
/// default), a default other than `all` (DESIGN.md §1), a typo that turns the tools off,
/// another variable name than the wrappers read.
@Suite("TerminalSurfaceTeamMCPPolicy")
struct TerminalSurfaceTeamMCPPolicyTests {
    /// The default spawn policy exports `all` under the wrappers' variable.
    @Test @MainActor func defaultIsAll() {
        let policy = FakeSpawnPolicyProvider().currentSpawnPolicy()
        #expect(policy.teamMCP == "all")
        #expect(TerminalSurface.teamMCPEnvironmentKey == "CMUX_TEAM_MCP")
    }

    /// The three modes pass as written (case and spaces ignored); anything else is the default.
    @Test func modesAreNormalized() {
        let cases = ["all": "all", " OFF ": "off", "Team": "team", "everywhere": "all", "": "all", "of": "all"]
        for (setting, mode) in cases {
            #expect(TerminalSurfaceSpawnPolicy.teamMCPMode(setting) == mode, "setting \(setting)")
        }
        var policy = FakeSpawnPolicyProvider.policy(teamMCP: "TEAM")
        #expect(policy.teamMCP == "team")
        policy = FakeSpawnPolicyProvider.policy(teamMCP: "sometimes")
        #expect(policy.teamMCP == "all")
    }
}

extension FakeSpawnPolicyProvider {
    /// A spawn policy with this `team.mcp` setting and every other value at the fake's.
    nonisolated static func policy(teamMCP: String) -> TerminalSurfaceSpawnPolicy {
        TerminalSurfaceSpawnPolicy(
            claudeHooksEnabled: true,
            customClaudePath: nil,
            subagentNotificationEnvironmentKey: "CMUX_TEST_SUPPRESS_SUBAGENT_NOTIFICATIONS",
            suppressSubagentNotifications: false,
            cursorHooksEnabled: true,
            geminiHooksEnabled: true,
            kiroHooksEnabled: true,
            kiroNotificationLevel: "all",
            ampHooksEnabled: true,
            shellIntegrationEnabled: false,
            watchGitStatusEnabled: false,
            showPullRequestsEnabled: false,
            teamMCP: teamMCP
        )
    }
}
