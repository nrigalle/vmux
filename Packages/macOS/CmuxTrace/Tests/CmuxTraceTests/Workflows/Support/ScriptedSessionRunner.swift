@testable import CmuxTrace

/// A stand-in for the app's session runner. New sessions end their first turns from ``turns``, text
/// sent to a session ends its turns from ``replies``, and later turns end when the test ends them; the
/// judge answers from ``verdict`` or holds the call until ``release(judgement:with:)``. Every call is
/// recorded, in order.
@MainActor
final class ScriptedSessionRunner: WorkflowSessionRunner {
    /// What the engine asked for, in order.
    enum Event: Hashable {
        case started(String)
        case sent(String, String)
        case judged(String)
        case disposed(String)
        case revealed(String)
        case endedSessions(String)
    }

    /// One judgement the engine asked for.
    struct JudgeCall {
        let goal: String
        let transcriptPath: String
        let request: WorkflowSessionRequest
    }

    /// Reason a held judgement gets when the run is stopped, as the real runner answers.
    static let cancelledJudgement = OrchestratorDecision.needsInput(reason: "Judging was cancelled by the user.")

    /// Turns a new session ends before it waits on the test.
    var turns: (WorkflowSessionRequest) -> [ScriptedTurn] = { _ in [.answer("done")] }
    /// Turns text sent to a session ends.
    var replies: (ScriptedSession, String) -> [ScriptedTurn] = { _, _ in [.answer("done")] }
    /// Why sending text to a session fails, or nil to deliver it.
    var sendFailure: (ScriptedSession, String) -> String? = { _, _ in nil }
    /// The judge's decision, or nil to hold the call.
    var verdict: (JudgeCall) -> OrchestratorDecision? = { _ in .success(summary: "ok") }
    /// Why a start fails, or nil to start the session.
    var startFailure: (WorkflowSessionRequest) -> String? = { _ in nil }
    /// Whether waits ignore task cancellation and only end when ``endSessions(ofRun:)`` closes their
    /// terminal, as a session stuck in its terminal would.
    var waitsIgnoreCancellation = false

    private(set) var events: [Event] = []
    private(set) var sessions: [ScriptedSession] = []
    private(set) var judgeCalls: [JudgeCall] = []
    /// Most sessions alive (started and not disposed) at once, measured at each start.
    private(set) var mostSessionsAlive = 0
    /// Most judgements in progress at once.
    private(set) var mostJudgementsAtOnce = 0
    private let conditions: ConditionWaiter
    private var judgementsInProgress = 0
    private var heldJudgements: [Int: CheckedContinuation<OrchestratorDecision, Never>] = [:]

    init(conditions: ConditionWaiter) {
        self.conditions = conditions
    }

    /// Requests of every started session, in order.
    var requests: [WorkflowSessionRequest] { sessions.map(\.request) }

    /// Positions in ``judgeCalls`` of the judgements waiting for release.
    var heldJudgementIndices: [Int] { heldJudgements.keys.sorted() }

    func start(_ request: WorkflowSessionRequest) async throws -> any WorkflowSession {
        if let reason = startFailure(request) { throw WorkflowSessionError(reason: reason) }
        let session = ScriptedSession(
            sessionID: request.resumeSessionID ?? "s\(sessions.count + 1)",
            request: request,
            turns: turns(request),
            runner: self
        )
        sessions.append(session)
        mostSessionsAlive = max(mostSessionsAlive, sessions.filter { !$0.isDisposed }.count)
        record(.started(session.sessionID))
        return session
    }

    func judge(goal: String, transcriptPath: String, request: WorkflowSessionRequest) async -> WorkflowJudgement {
        let call = JudgeCall(goal: goal, transcriptPath: transcriptPath, request: request)
        let index = judgeCalls.count
        judgeCalls.append(call)
        judgementsInProgress += 1
        mostJudgementsAtOnce = max(mostJudgementsAtOnce, judgementsInProgress)
        record(.judged(goal))
        let decision: OrchestratorDecision
        if let immediate = verdict(call) {
            decision = immediate
        } else {
            decision = await hold(index)
        }
        judgementsInProgress -= 1
        return WorkflowJudgement(decision: decision, sessionID: "judge-\(index + 1)")
    }

    func endSessions(ofRun runID: String) async {
        record(.endedSessions(runID))
        guard waitsIgnoreCancellation else { return }
        for session in sessions where session.request.runID == runID {
            session.closeTerminal()
        }
    }

    /// Answers the held judgement at `index` of ``judgeCalls``.
    func release(judgement index: Int, with decision: OrchestratorDecision) {
        heldJudgements.removeValue(forKey: index)?.resume(returning: decision)
    }

    /// Records an event and re-checks the test's conditions.
    func record(_ event: Event) {
        events.append(event)
        conditions.changed()
    }

    /// Re-checks the test's conditions after a session changed.
    func changed() {
        conditions.changed()
    }

    private func hold(_ index: Int) async -> OrchestratorDecision {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: Self.cancelledJudgement)
                } else {
                    heldJudgements[index] = continuation
                }
                conditions.changed()
            }
        } onCancel: {
            Task { @MainActor in self.release(judgement: index, with: Self.cancelledJudgement) }
        }
    }
}
