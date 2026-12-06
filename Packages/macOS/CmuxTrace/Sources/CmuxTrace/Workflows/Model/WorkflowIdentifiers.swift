import Foundation

/// Builds workflow ids, run ids and run names from explicit inputs (time and randomness are passed in
/// so ids are testable).
public struct WorkflowIdentifiers: Sendable {
    /// Longest run name kept, in UTF-16 units.
    public static let maxRunNameLength = 120

    /// Creates the builder.
    public init() {}

    /// An id such as `daily-release-prep-mfq3x9k2`: the lowercased name with every run of characters
    /// other than `a-z0-9` turned into one `-`, outer dashes removed, cut to 32 characters (`workflow`
    /// when nothing is left), then `-` and the creation time in base 36.
    /// - Parameters:
    ///   - name: Workflow name.
    ///   - createdAtMs: Creation time, epoch milliseconds.
    public func workflowID(name: String, createdAtMs: Double) -> String {
        var slug = String.UnicodeScalarView()
        var pendingDash = false
        for scalar in name.lowercased().unicodeScalars {
            let isSlugCharacter = (scalar.value >= 0x61 && scalar.value <= 0x7A) || scalar.isASCIIDigit
            guard isSlugCharacter else {
                pendingDash = true
                continue
            }
            if pendingDash, !slug.isEmpty { slug.append("-") }
            pendingDash = false
            slug.append(scalar)
        }
        let base = slug.isEmpty ? "workflow" : String(String(slug).prefix(32))
        return "\(base)-\(String(Int64(createdAtMs.rounded(.down)), radix: 36))"
    }

    /// A run id such as `2026-09-28_14-03-12_lflr`: the UTC start second, then a random base-36 suffix.
    /// - Parameters:
    ///   - startedAtMs: Start time, epoch milliseconds.
    ///   - randomFraction: A random number in `0..<1`.
    public func runID(startedAtMs: Double, randomFraction: Double) -> String {
        let time = LocalClock(timeZone: TimeZone(identifier: "UTC") ?? .gmt).fields(of: startedAtMs)
        let date = "\(padded(time.year, to: 4))-\(padded(time.month + 1, to: 2))-\(padded(time.day, to: 2))"
        let clock = "\(padded(time.hour, to: 2))-\(padded(time.minute, to: 2))-\(padded(time.second, to: 2))"
        let suffix = String(Int64((randomFraction * 1_000_000).rounded(.down)), radix: 36)
        return "\(date)_\(clock)_\(suffix)"
    }

    /// A run name as stored: trimmed and cut to ``maxRunNameLength`` UTF-16 units.
    public func runName(_ raw: String) -> String {
        raw.javaScriptTrimmed.utf16Prefix(Self.maxRunNameLength)
    }

    private func padded(_ value: Int, to width: Int) -> String {
        let text = String(value)
        return String(repeating: "0", count: Swift.max(0, width - text.count)) + text
    }
}
