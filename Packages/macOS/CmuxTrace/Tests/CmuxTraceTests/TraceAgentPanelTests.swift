import Foundation
import Testing
@testable import CmuxTrace

@Suite("Agent panel identity")
struct TraceAgentPanelTests {
    @Test func conflictingProvidersCannotInventAnIdentityOrActivity() {
        let panel = TraceAgentPanel(panelID: UUID(), candidateProviders: [.claude, .codex])
        #expect(panel.provider == nil)
        #expect(panel.activity == .unknown)
        let workspace = TraceWorkspaceSnapshot(
            id: UUID(), title: "Fixture", directory: nil, gitBranch: nil, isGitDirty: false,
            pullRequestNumber: nil, listeningPorts: [], unreadCount: 0, latestNotificationText: nil,
            isPinned: false, agentPanels: [panel]
        )
        #expect(TraceWorkspaceStatus(workspace: workspace, lastActivity: { _ in nil }) == .unknown(nil))
        let assigned = workspace.assigned(toRun: "fixture-run")
        #expect(assigned.agentPanels == [panel])
        #expect(assigned.agentPanels[0].provider == nil)
        #expect(assigned.activity == .unknown)
    }

    @Test func oneUnconfirmedProviderDoesNotBecomeWorking() {
        let panel = TraceAgentPanel(panelID: UUID(), candidateProviders: [.codex])
        #expect(panel.provider == .codex)
        #expect(panel.activity == .unknown)
    }
}
