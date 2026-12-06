/// Reads and writes workflow triggers. Reading is forgiving: an invalid or unknown trigger is dropped,
/// never an error, and the legacy `{"kind":"schedule","intervalMs":N}` shape becomes an interval.
struct WorkflowTriggerCodec: Sendable {
    /// The valid triggers of `value`, in order; anything but an array reads as no triggers.
    func decode(_ value: JSONValue?) -> [WorkflowTrigger] {
        guard let items = value?.arrayValue else { return [] }
        var triggers: [WorkflowTrigger] = []
        for item in items {
            guard let object = item.objectValue else { continue }
            let isEnabled = object["enabled"]?.boolValue != false
            switch object.string("kind") {
            case "schedule":
                if let recurrence = decodeRecurrence(object.object("recurrence")) ?? legacyInterval(object) {
                    triggers.append(.schedule(recurrence: recurrence, isEnabled: isEnabled))
                }
            case "webhook":
                if let token = object.string("token") {
                    triggers.append(.webhook(token: token, isEnabled: isEnabled))
                }
            default:
                continue
            }
        }
        return triggers
    }

    /// The JSON array of `triggers`.
    func encode(_ triggers: [WorkflowTrigger]) -> JSONValue {
        .array(triggers.map { trigger in
            switch trigger {
            case let .schedule(recurrence, isEnabled):
                return .object(JSONObject([
                    ("kind", .string("schedule")), ("enabled", .bool(isEnabled)), ("recurrence", encode(recurrence)),
                ]))
            case let .webhook(token, isEnabled):
                return .object(JSONObject([("kind", .string("webhook")), ("token", .string(token)), ("enabled", .bool(isEnabled))]))
            }
        })
    }

    private func encode(_ recurrence: ScheduleRecurrence) -> JSONValue {
        switch recurrence {
        case let .interval(everyMs):
            return .object(JSONObject([("type", .string("interval")), ("everyMs", .number(everyMs))]))
        case let .daily(atMinute):
            return .object(JSONObject([("type", .string("daily")), ("atMinute", .number(Double(atMinute)))]))
        case let .weekly(weekdays, atMinute):
            return .object(JSONObject([
                ("type", .string("weekly")), ("weekdays", .array(weekdays.map { .number(Double($0)) })),
                ("atMinute", .number(Double(atMinute))),
            ]))
        case let .monthly(day, atMinute):
            return .object(JSONObject([
                ("type", .string("monthly")), ("day", .number(Double(day))), ("atMinute", .number(Double(atMinute))),
            ]))
        }
    }

    private func decodeRecurrence(_ object: JSONObject?) -> ScheduleRecurrence? {
        guard let object else { return nil }
        let atMinute = object.number("atMinute").map(clampMinute)
        switch object.string("type") {
        case "interval":
            guard let everyMs = object.number("everyMs"), everyMs.isSafeInteger, everyMs > 0 else { return nil }
            return .interval(everyMs: everyMs)
        case "daily":
            return atMinute.map { .daily(atMinute: $0) }
        case "weekly":
            let weekdays = (object.array("weekdays") ?? []).compactMap(\.numberValue).filter { day in
                day.isJavaScriptInteger && day >= 0 && day <= 6
            }.map { Int($0) }
            guard let atMinute, !weekdays.isEmpty else { return nil }
            return .weekly(weekdays: weekdays, atMinute: atMinute)
        case "monthly":
            guard let atMinute, let day = object.number("day"), day.isJavaScriptInteger, day >= 1, day <= 31 else { return nil }
            return .monthly(day: Int(day), atMinute: atMinute)
        default:
            return nil
        }
    }

    /// The legacy field is only checked for being positive; validation rejects a fractional value later.
    private func legacyInterval(_ trigger: JSONObject) -> ScheduleRecurrence? {
        guard let intervalMs = trigger.number("intervalMs"), intervalMs > 0 else { return nil }
        return .interval(everyMs: intervalMs)
    }

    /// Minutes after midnight rounded like `Math.round` and clamped to 0…1439.
    private func clampMinute(_ minute: Double) -> Int {
        Int(Swift.min(1_439, Swift.max(0, minute.javaScriptRounded)))
    }
}
