/// Reasoning effort of a workflow step, passed to the agent CLI (`claude --effort` or Codex's reasoning effort).
public enum EffortLevel: String, Sendable, Hashable, CaseIterable {
    case low
    case medium
    case high
    /// Between high and max.
    case xhigh
    /// No token cap; Claude only.
    case max
    /// Codex's level above xhigh; Codex only.
    case ultra

    /// Effort of the supporting sessions: judges, loop evaluators, mergers and llm reduces.
    public static let orchestration = EffortLevel.medium

    /// Whether `provider` accepts this level: Claude runs low through max, Codex low through xhigh and
    /// then ultra. Which levels a given model offers is the picker's business.
    public func isSupported(by provider: SessionProvider) -> Bool {
        switch self {
        case .low, .medium, .high, .xhigh: return true
        case .max: return provider == .claude
        case .ultra: return provider == .codex
        }
    }
}
