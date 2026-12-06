/// What starts a workflow without a click. Triggers fire only while the app is running.
public enum WorkflowTrigger: Sendable, Hashable {
    /// A recurring time.
    case schedule(recurrence: ScheduleRecurrence, isEnabled: Bool)
    /// A local HTTP request carrying the secret `token`.
    case webhook(token: String, isEnabled: Bool)

    /// Whether the trigger may fire.
    public var isEnabled: Bool {
        switch self {
        case let .schedule(_, isEnabled), let .webhook(_, isEnabled): return isEnabled
        }
    }
}
