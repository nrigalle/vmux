import CMUXAgentLaunch
import CmuxAgentJournal
import Foundation

// The team board's hook facts in the app (DESIGN.md §1 App 1, §4 unit 5): every attributed,
// canonical agent journal event the lifecycle consumer sees, live or replayed at startup, is
// folded per runtime pane (VmuxTeamHookFold, CMUXAgentLaunch). The team center
// (VmuxTeamNotifier.swift) reads the records at each tick. Cost: O(1) an event under one lock.

/// The hook records of every pane, fed by AgentJournalLifecycleCenter in journal order.
final class VmuxTeamHookTap: @unchecked Sendable {
    static let shared = VmuxTeamHookTap()

    // Lock justification: events arrive on the journal consumer task, reads come from the team
    // center's queue; the guarded state is one small dictionary.
    private let lock = NSLock()
    private var fold = VmuxTeamHookFold()

    /// Folds one canonical journal event (its surface already mapped through restore aliases).
    func observe(_ event: AgentJournalEvent) {
        guard event.isAttributed, let surface = event.surfaceId else { return }
        let draft = event.draft
        let mapped = VmuxTeamHookFold.Event(kind: draft.kind.rawValue, sequence: event.sequence, occurredAtMs: draft.occurredAtMs,
                                            pendingWork: draft.pendingWork, declaredPhase: draft.declaredPhase?.rawValue, detail: draft.detail,
                                            nativeEvent: draft.nativeEvent, session: draft.sessionId, subagent: draft.isSubagent)
        lock.withLock { _ = fold.apply(mapped, pane: surface.uppercased()) }
    }

    /// The record of each runtime pane id (upper case).
    func records() -> [String: VmuxTeamHookRecord] {
        lock.withLock { fold.records }
    }
}
