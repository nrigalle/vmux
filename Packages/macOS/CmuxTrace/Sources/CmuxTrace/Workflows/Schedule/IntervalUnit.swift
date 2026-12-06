/// A unit the trigger editor uses to show and enter interval lengths.
public enum IntervalUnit: String, Sendable, Hashable, CaseIterable {
    case seconds
    case minutes
    case hours
    case days
    case weeks

    /// Length of one unit in milliseconds.
    public var milliseconds: Double {
        switch self {
        case .seconds: return 1_000
        case .minutes: return 60_000
        case .hours: return 3_600_000
        case .days: return 86_400_000
        case .weeks: return 604_800_000
        }
    }

    /// The largest unit dividing `everyMs` exactly, with the count; else the milliseconds rounded to
    /// whole seconds (at least one).
    public static func split(_ everyMs: Double) -> (value: Double, unit: IntervalUnit) {
        for unit in allCases.reversed() where everyMs >= unit.milliseconds && everyMs.truncatingRemainder(dividingBy: unit.milliseconds) == 0 {
            return (everyMs / unit.milliseconds, unit)
        }
        return (Swift.max(1, (everyMs / 1_000).javaScriptRounded), .seconds)
    }

    /// Milliseconds of `value` units, the value rounded like `Math.round` and at least one.
    public func milliseconds(of value: Double) -> Double {
        Swift.max(1, value.javaScriptRounded) * milliseconds
    }
}
