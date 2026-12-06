@testable import CmuxTrace

/// A deterministic SplitMix64 generator producing random JSON shaped like workflow and run files,
/// so decoders are exercised past their first guard.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }

    private static let keys = [
        "schemaVersion", "id", "name", "createdAtMs", "updatedAtMs", "blocks", "triggers", "kind", "prompt", "model",
        "effort", "workers", "mergerGoal", "mergerModel", "loopBackToBlockId", "goal", "maxIterations", "evaluatorModel",
        "concurrency", "listVar", "itemVar", "outputVar", "columns", "type", "recurrence", "runId", "pipelineId", "cwd",
        "pipelineSnapshot", "status", "sessions", "parallel", "workerRuns", "mergerSessions", "mergerStatus", "variables",
    ]
    private static let strings = [
        "worker", "parallel", "loop", "pool", "input", "schedule", "webhook", "interval", "weekly", "done", "running",
        "claude-opus-5-5", "medium", "", "x", "default", "stuck",
    ]

    mutating func jsonValue(depth: Int) -> JSONValue {
        let choice = Int.random(in: 0..<(depth > 4 ? 5 : 8), using: &self)
        switch choice {
        case 0: return .null
        case 1: return .bool(Bool.random(using: &self))
        case 2: return .number([0, 1, 2, -1, 1.5, 1e300, 20, 1_440].randomElement(using: &self)!)
        case 3, 4: return .string(Self.strings.randomElement(using: &self)!)
        case 5: return .array((0..<Int.random(in: 0...3, using: &self)).map { _ in jsonValue(depth: depth + 1) })
        default:
            var object = JSONObject()
            for _ in 0..<Int.random(in: 0...8, using: &self) {
                object[Self.keys.randomElement(using: &self)!] = jsonValue(depth: depth + 1)
            }
            return .object(object)
        }
    }
}
