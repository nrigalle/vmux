import CmuxTrace
import Foundation
import Testing
@testable import CmuxTraceUI

/// The line of state under a workspace's name in the sidebar.
@MainActor
@Suite("Workspace row")
struct WorkspacePresenterTests {
    private func statusLine(_ activities: [TraceAgentActivity], notification: String? = nil) throws -> String {
        let window = try HubTestWindow()
        let presenter = WorkspacePresenter(sessions: window.model.sessions, format: TraceFormat(locale: Locale(identifier: "en_US")), now: Date())
        return presenter.row(for: workspace(activities, notification: notification), isSelected: false).statusLine
    }

    /// Build the same snapshot for sidebar and details assertions.
    private func workspace(_ activities: [TraceAgentActivity], notification: String? = nil) -> TraceWorkspaceSnapshot {
        let panels = activities.enumerated().map { index, activity in
            TraceAgentPanel(panelID: UUID(), provider: index % 2 == 0 ? .claude : .codex, activity: activity)
        }
        return workspace(panels: panels, notification: notification)
    }

    /// Build snapshots with an unresolved identity as well as known providers.
    private func workspace(panels: [TraceAgentPanel], notification: String? = nil) -> TraceWorkspaceSnapshot {
        TraceWorkspaceSnapshot(
            id: UUID(), title: "billing-export", directory: "/tmp/billing", gitBranch: "main", isGitDirty: false, pullRequestNumber: nil,
            listeningPorts: [], unreadCount: 0, latestNotificationText: notification, isPinned: false, agentPanels: panels
        )
    }

    @Test func ambiguousProviderIsOneUnknownAgentWithoutProviderMetadata() throws {
        let window = try HubTestWindow()
        let presenter = WorkspacePresenter(sessions: window.model.sessions, format: TraceFormat(locale: Locale(identifier: "en_US")), now: Date())
        let ambiguous = TraceAgentPanel(panelID: UUID(), candidateProviders: [.claude, .codex])
        let snapshot = workspace(panels: [ambiguous])
        #expect(presenter.row(for: snapshot, isSelected: false).statusLine == "Agent identity unknown")
        let details = presenter.details(for: snapshot)
        #expect(details.agents.count == 1)
        #expect(details.agents[0].name == "Unknown agent")
        #expect(details.agents[0].status == "Unknown")
        #expect(details.agents[0].glyph == .none)
        #expect(details.agents[0].detail.isEmpty)
        let mixed = workspace(panels: [ambiguous, TraceAgentPanel(panelID: UUID(), provider: .codex, activity: .running)])
        #expect(presenter.row(for: mixed, isSelected: false).statusLine == "2 agents, 1 working, 1 unknown")
    }

    @Test func severalAgentsAreCountedWithHowManyWork() throws {
        #expect(try statusLine([.running, .running, .idle, .running, .idle]) == "5 agents, 3 working")
        #expect(try statusLine([.idle, .running]) == "2 agents, 1 working")
        #expect(try statusLine([.idle, .idle, .idle]) == "3 agents, idle")
    }

    @Test func unknownActivityIsSeparateFromConfirmedWorkAndIdle() throws {
        #expect(try statusLine([.unknown, .unknown]) == "2 agents, 0 working, 2 unknown")
        #expect(try statusLine([.idle, .unknown]) == "2 agents, 0 working, 1 unknown")
        #expect(try statusLine([.unknown, .idle, .idle]) == "3 agents, 0 working, 1 unknown")
        #expect(try statusLine([.running, .unknown]) == "2 agents, 1 working, 1 unknown")
    }

    @Test func oneUnknownAgentDoesNotInheritARunningSummary() throws {
        #expect(try statusLine([.unknown]) == "Claude status unknown")
        let snapshot = workspace([.unknown])
        #expect(TraceWorkspaceStatus(workspace: snapshot, lastActivity: { _ in nil }) == .unknown(.claude))
    }

    @Test func unknownAgentDetailsUseANeutralStatusAndGlyph() throws {
        let window = try HubTestWindow()
        let presenter = WorkspacePresenter(sessions: window.model.sessions, format: TraceFormat(locale: Locale(identifier: "en_US")), now: Date())
        let details = presenter.details(for: workspace([.unknown, .running, .idle]))
        #expect(details.agents[0].status == "Unknown")
        #expect(details.agents[0].glyph == .none)
        #expect(details.agents[1].status == "Running")
        #expect(details.agents[1].glyph == .running)
        #expect(details.agents[2].status == "Idle")
        #expect(details.agents[2].glyph == .idle)
    }

    @Test func anAgentThatNeedsThePersonStillComesFirst() throws {
        #expect(try statusLine([.running, .needsInput, .idle]) == "Codex needs you")
        #expect(try statusLine([.running, .needsInput], notification: "Allow the migration?") == "Codex needs you: Allow the migration?")
        #expect(try statusLine([.unknown, .needsInput]) == "Codex needs you")
    }

    @Test func oneAgentKeepsItsOwnLine() throws {
        #expect(try statusLine([.running]) == "Claude running")
        #expect(try statusLine([.idle]) == "Claude idle")
        #expect(try statusLine([]) == "main · /tmp/billing")
    }
}
