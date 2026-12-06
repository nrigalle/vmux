/// Why a workflow cannot be saved or run; raw values are the codes Claude Trace uses.
public enum WorkflowValidationCode: String, Sendable, Hashable, CaseIterable {
    case emptyName = "empty-name"
    case noBlocks = "no-blocks"
    case blockEmptyName = "block-empty-name"
    case invalidBlockID = "invalid-block-id"
    case blockEmptyPrompt = "block-empty-prompt"
    case duplicateBlockID = "duplicate-block-id"
    case parallelNeedsWorker = "parallel-needs-worker"
    case parallelTooManyWorkers = "parallel-too-many-workers"
    case parallelInvalidWorkerID = "parallel-invalid-worker-id"
    case parallelDuplicateWorkerID = "parallel-duplicate-worker-id"
    case loopNeedsIterations = "loop-needs-iterations"
    case loopNeedsTarget = "loop-needs-target"
    case loopEmptyGoal = "loop-empty-goal"
    case mergerEmptyGoal = "merger-empty-goal"
    case scriptEmptyCode = "script-empty-code"
    case httpEmptyURL = "http-empty-url"
    case httpInvalidURL = "http-invalid-url"
    case fileEmptyPath = "file-empty-path"
    case invalidOutputVar = "invalid-output-var"
    case conditionEmptyExpression = "condition-empty-expression"
    case waitInvalidDuration = "wait-invalid-duration"
    case reduceEmptyInput = "reduce-empty-input"
    case evaluatorEmptyGoal = "evaluator-empty-goal"
    case mapEmptyList = "map-empty-list"
    case mapInvalidItemVar = "map-invalid-item-var"
    case poolEmptyList = "pool-empty-list"
    case poolInvalidItemVar = "pool-invalid-item-var"
    case poolInvalidConcurrency = "pool-invalid-concurrency"
    case inputNoColumns = "input-no-columns"
    case inputColumnEmptyKey = "input-column-empty-key"
    case inputColumnInvalidKey = "input-column-invalid-key"
    case inputColumnEmptyLabel = "input-column-empty-label"
    case inputDuplicateColumnKey = "input-duplicate-column-key"
    case inputEnumNeedsOptions = "input-enum-needs-options"
    case loopTargetMissing = "loop-target-missing"
    case loopTargetNotEarlier = "loop-target-not-earlier"
    case conditionTargetMissing = "condition-target-missing"
    case conditionTargetNotLater = "condition-target-not-later"
    case triggerInvalidSchedule = "trigger-invalid-schedule"
    case triggerEmptyToken = "trigger-empty-token"
    /// An agent id breaks the block id rules.
    case agentInvalidID = "agent-invalid-id"
    /// Two agents share an id.
    case agentDuplicateID = "agent-duplicate-id"
    /// An agent has no name.
    case agentEmptyName = "agent-empty-name"
    /// The agent's effort is not one its provider runs.
    case agentUnsupportedEffort = "agent-unsupported-effort"
    /// A block or the judge names an agent the workflow does not define.
    case unknownAgent = "unknown-agent"
    /// A step without an agent asks Claude for an effort only Codex runs.
    case blockUnsupportedEffort = "block-unsupported-effort"
    /// A message has nothing to send.
    case messageEmptyText = "message-empty-text"
    /// A message names no agent.
    case messageNeedsTarget = "message-needs-target"
    /// A message has a goal made of blanks.
    case messageEmptyGoal = "message-empty-goal"
    /// A message goes to an agent no earlier step uses.
    case messageTargetNotUsed = "message-target-not-used"
}
