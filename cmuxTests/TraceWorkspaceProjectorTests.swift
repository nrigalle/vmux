import CmuxFoundation
import CmuxTrace
import Foundation
import Testing

#if canImport(cmux_DEV)
@testable import cmux_DEV
#elseif canImport(cmux)
@testable import cmux
#endif

/// Value-only projection fixtures: no Workspace, live singleton, process or terminal is created.
@MainActor
@Suite("Trace workspace agents")
struct TraceWorkspaceProjectorTests {
    private let identity = AgentPIDProcessIdentity(pid: 42, startSeconds: 100, startMicroseconds: 20)

    /// An exact cached session whose current-generation identity is supplied by each test.
    private func entry(updatedAt: TimeInterval = 101, lifecycle: AgentHibernationLifecycleState = .running) -> RestorableAgentSessionIndex.Entry {
        RestorableAgentSessionIndex.Entry(
            snapshot: SessionRestorableAgentSnapshot(kind: .codex, sessionId: "fixture", workingDirectory: nil, launchCommand: nil),
            lifecycle: lifecycle, updatedAt: updatedAt, processLiveness: .running, hasRecordedProcessID: true,
            processIDs: [42], processIdentities: [42: identity], agentProcessIDs: [42],
            agentProcessIdentities: [42: identity], hibernationPanelProcessIDs: [], terminationProcessIDs: [],
            terminationProcessIdentities: [:], containsUnrelatedProcess: false
        )
    }

    @Test func closedPanelsCannotContributeAgentsOrTriggerProcessProbes() {
        let closed = UUID()
        var probes = 0
        let panels = CmuxTraceWorkspaceProjector.agentPanels(
            terminalIDs: [], lifecycle: [closed: ["codex": .running]], entries: [closed: entry()],
            currentIdentity: { _ in probes += 1; return identity }
        )
        #expect(panels.isEmpty)
        #expect(probes == 0)
    }

    @Test func twoStaleProviderKeysProduceOneUnresolvedTerminal() throws {
        let panelID = UUID()
        var probes = 0
        let panels = CmuxTraceWorkspaceProjector.agentPanels(
            terminalIDs: [panelID], lifecycle: [panelID: ["claude_code": .running, "codex": .running]],
            entries: [:], currentIdentity: { _ in probes += 1; return nil }
        )
        #expect(panels.count == 1)
        let panel = try #require(panels.first)
        #expect(panel.provider == nil)
        #expect(panel.candidateProviders == [.claude, .codex])
        #expect(panel.activity == .unknown)
        #expect(probes == 0)
    }

    @Test func currentProviderWinsOverStaleOtherProviderKey() throws {
        let panelID = UUID()
        let panels = CmuxTraceWorkspaceProjector.agentPanels(
            terminalIDs: [panelID], lifecycle: [panelID: ["claude_code": .running, "codex": .idle]],
            entries: [panelID: entry()], currentIdentity: { _ in identity }
        )
        #expect(panels.count == 1)
        let panel = try #require(panels.first)
        #expect(panel.provider == .codex)
        #expect(panel.activity == .running)
    }

    @Test func missingOrReusedPIDNeverRetainsLegacyWorking() throws {
        let panelID = UUID()
        let reused = AgentPIDProcessIdentity(pid: 42, startSeconds: 200, startMicroseconds: 20)
        for current: AgentPIDProcessIdentity? in [nil, reused] {
            let panels = CmuxTraceWorkspaceProjector.agentPanels(
                terminalIDs: [panelID], lifecycle: [panelID: ["codex": .running]],
                entries: [panelID: entry()], currentIdentity: { _ in current }
            )
            let panel = try #require(panels.first)
            #expect(panel.provider == .codex)
            #expect(panel.activity == .unknown)
        }
    }

    @Test func activityOlderThanTheMatchingProcessIsUnknown() throws {
        let panelID = UUID()
        let panels = CmuxTraceWorkspaceProjector.agentPanels(
            terminalIDs: [panelID], lifecycle: [panelID: ["codex": .running]],
            entries: [panelID: entry(updatedAt: 99)], currentIdentity: { _ in identity }
        )
        #expect(try #require(panels.first).activity == .unknown)
    }

    /// Upstream's "waiting on background work" state (turn over, a background task alive)
    /// shows at rest in the Trace sidebar, from the live index entry and from the mapping alone.
    @Test func backgroundWorkPendingReadsAsAtRest() throws {
        let panelID = UUID()
        let panels = CmuxTraceWorkspaceProjector.agentPanels(
            terminalIDs: [panelID], lifecycle: [panelID: ["codex": .backgroundWorkPending]],
            entries: [panelID: entry(lifecycle: .backgroundWorkPending)], currentIdentity: { _ in identity }
        )
        let panel = try #require(panels.first)
        #expect(panel.provider == .codex)
        #expect(panel.activity == .idle)
        #expect(CmuxTraceWorkspaceProjector.activity(.backgroundWorkPending) == .idle)
        #expect(CmuxTraceWorkspaceProjector.activity(.running) == .running)
    }
}
