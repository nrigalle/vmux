/// The prompt that asks a judge session whether a step accomplished its task.
///
/// The judge answers with exactly one `SUCCESS:`, `FAILED:`, `NEEDS_INPUT:` or `LOOP_DONE:` line, read
/// back by ``OrchestratorDecision/init(parsing:)``.
public struct OrchestratorPrompt: Sendable {
    private static let instructions = """
    You are a Claude Trace workflow orchestrator. Your job is to judge whether the previous worker step completed its assigned task.

    You will be given the worker's task goal and the tail of its conversation (the events the worker produced while running).

    Decide ONE of:
    - SUCCESS: the task was accomplished
    - FAILED: the worker clearly did not accomplish the task and waiting or retrying the same turn will not fix it (errors, refusal, wrong result, gave up)
    - NEEDS_INPUT: the worker asked the user a question or is stuck waiting on a human
    - LOOP_DONE: only for loop-evaluator calls, indicates the loop's overall goal is met and further iterations are unnecessary

    Respond with EXACTLY ONE LINE in one of these formats, with NO additional text before or after:
    SUCCESS: <one sentence summary of what the worker accomplished>
    FAILED: <one sentence stating what went wrong>
    NEEDS_INPUT: <one sentence describing what the user must clarify>
    LOOP_DONE: <one sentence summary of the final loop result>
    """

    /// Creates the prompt builder.
    public init() {}

    /// The judge prompt for a step.
    /// - Parameters:
    ///   - taskGoal: What the step was asked to do.
    ///   - conversationTail: Digest of the step's transcript, see ``ConversationDigest``.
    public func prompt(taskGoal: String, conversationTail: String) -> String {
        """
        \(Self.instructions)

        <task_goal>
        \(taskGoal)
        </task_goal>

        <worker_conversation_tail>
        \(conversationTail.isEmpty ? "(no events captured)" : conversationTail)
        </worker_conversation_tail>

        Now respond with EXACTLY ONE line matching one of the formats above.
        """
    }
}
