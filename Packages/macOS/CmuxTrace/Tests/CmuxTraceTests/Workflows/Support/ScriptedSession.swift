import Foundation
@testable import CmuxTrace

/// An agent session driven by its test: queued turns end as soon as the engine waits for them, later
/// ones when the test calls ``end(_:)``; text sent to it queues the runner's scripted replies. A Stop
/// ends a pending wait with `.aborted`.
@MainActor
final class ScriptedSession: WorkflowSession {
    nonisolated let sessionID: String
    nonisolated let transcriptPath: String
    /// The request that started the session.
    let request: WorkflowSessionRequest
    /// Waits the engine made on this session.
    private(set) var waits = 0
    /// Whether a wait ended because the run was stopped or a sibling failed.
    private(set) var wasAborted = false
    /// Whether the engine disposed the session.
    private(set) var isDisposed = false
    /// Texts the engine sent, in order.
    private(set) var sent: [String] = []
    private weak var runner: ScriptedSessionRunner?
    private var queued: [ScriptedTurn]
    private var pendingWait: CheckedContinuation<WorkflowTurnEnd, Never>?
    private var answer = ""

    init(sessionID: String, request: WorkflowSessionRequest, turns: [ScriptedTurn], runner: ScriptedSessionRunner) {
        self.sessionID = sessionID
        transcriptPath = "/transcripts/\(sessionID).jsonl"
        self.request = request
        queued = turns
        self.runner = runner
    }

    /// Whether the engine waits for a turn the test has not ended yet.
    var isWaiting: Bool { pendingWait != nil }

    func waitForTurnEnd(since: Date) async -> WorkflowTurnEnd {
        waits += 1
        if !queued.isEmpty {
            let turn = queued.removeFirst()
            answer = turn.answer
            return turn.end
        }
        if runner?.waitsIgnoreCancellation == true {
            return await withCheckedContinuation { continuation in
                pendingWait = continuation
                runner?.changed()
            }
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    wasAborted = true
                    continuation.resume(returning: .aborted)
                } else {
                    pendingWait = continuation
                }
                runner?.changed()
            }
        } onCancel: {
            Task { @MainActor in self.abortWait() }
        }
    }

    /// Ends the turn the engine waits for, or queues it when the engine is not waiting yet.
    func end(_ turn: ScriptedTurn) {
        guard let pendingWait else {
            queued.append(turn)
            return
        }
        self.pendingWait = nil
        answer = turn.answer
        pendingWait.resume(returning: turn.end)
    }

    /// Ends a pending wait the way killing the session's terminal does.
    func closeTerminal() {
        guard let pendingWait else { return }
        self.pendingWait = nil
        pendingWait.resume(returning: .terminalClosed)
    }

    func send(_ text: String) async throws {
        if let reason = runner?.sendFailure(self, text) { throw WorkflowSessionError(reason: reason) }
        sent.append(text)
        runner?.record(.sent(sessionID, text))
        for turn in runner?.replies(self, text) ?? [] {
            end(turn)
        }
    }

    func lastAssistantText() async -> String {
        answer
    }

    func reveal() async {
        runner?.record(.revealed(sessionID))
    }

    func dispose() async {
        guard !isDisposed else { return }
        isDisposed = true
        runner?.record(.disposed(sessionID))
    }

    private func abortWait() {
        guard let pendingWait else { return }
        self.pendingWait = nil
        wasAborted = true
        pendingWait.resume(returning: .aborted)
        runner?.changed()
    }
}
