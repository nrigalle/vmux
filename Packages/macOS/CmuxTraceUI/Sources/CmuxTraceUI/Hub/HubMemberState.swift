import CmuxTrace
import SwiftUI

/// Draws literal hook activity and terminal availability in the hub and roster.
struct HubMemberState {
    /// SF Symbol that carries the state without color.
    let symbol: String
    let word: String
    let tint: Color
    /// Whether the member is at work, the one state the hub marks with its running color.
    var isWorking = false
    /// Whether a Stop or SessionEnd hook was reported.
    var isStopped = false
    /// One line more under the word: why it waits, what blocks it, when it was last seen.
    var detail: String?

    /// "Working".
    static var workingWord: String {
        String(localized: "trace.link.working", defaultValue: "Working", bundle: .module)
    }

    /// "Stopped".
    static var stoppedWord: String {
        String(localized: "trace.hub.state.stopped", defaultValue: "Stopped", bundle: .module)
    }

    /// A member let go, or on its way out or back (L15): its roster word, quiet.
    static func staffed(_ word: String) -> HubMemberState {
        HubMemberState(symbol: "moon.zzz", word: word, tint: .traceTertiary)
    }

    /// A state from its glyph, word and color; the flags are set after.
    private init(symbol: String, word: String, tint: Color) {
        self.symbol = symbol
        self.word = word
        self.tint = tint
    }

    /// The state the app says a member's session is in, with nothing else known.
    /// - Parameter now: The time an idle member's duration is counted to.
    init(activity: HubMemberActivity, now: Date = Date()) {
        self.init(activity: activity, wait: nil, now: now)
    }

    /// The one state the hub draws for a member.
    /// - Parameters:
    ///   - activity: What the app sees its session doing; nil when the app says nothing.
    ///   - wait: The host's terminal availability and hook-confirmed dialog state.
    ///   - isTeamPaused: Whether the person paused the team's messages.
    ///   - now: The time durations are counted to.
    ///   - format: The clock "Last seen" is said in.
    init(activity: HubMemberActivity?, wait: SessionLinkWait?, isTeamPaused: Bool = false, now: Date = Date(), format: TraceFormat = TraceFormat()) {
        // A confirmed dialog holds delivery even while a provider still reports an active turn.
        if let wait {
            self.init(wait: wait)
        } else if let activity {
            self.init(activity: activity, now: now, isTeamPaused: isTeamPaused, format: format)
        } else {
            self.init(wait: wait)
        }
    }

    /// The state of a session alone, in the context of its team.
    private init(activity: HubMemberActivity, now: Date, isTeamPaused: Bool, format: TraceFormat) {
        switch activity {
        case .working:
            self.init(symbol: "circle.fill", word: Self.workingWord, tint: .traceRunning)
            isWorking = true
        case let .stopped(since):
            // A reported stop stays quiet however long.
            self.init(symbol: "circle", word: Self.stoppedWord + " · " + HubStoppedDuration.text(now.timeIntervalSince(since)), tint: .traceSecondary)
            isStopped = true
            if isTeamPaused {
                detail = String(localized: "trace.hub.state.messagesPaused", defaultValue: "Messages are paused", bundle: .module)
            }
        case .atQuestion:
            self.init(wait: .atQuestion)
        case let .exited(lastSeen):
            self.init(wait: .notRunning)
            if let lastSeen {
                detail = String.localizedStringWithFormat(String(localized: "trace.hub.state.lastSeen", defaultValue: "Last seen %@", bundle: .module), HubClock.time(lastSeen, now: now, format: format))
            }
        case let .unknown(evidence):
            self.init(wait: nil)
            detail = evidence.isEmpty ? nil : evidence
        }
    }

    /// Shows host-confirmed availability without treating missing evidence as a stopped task.
    init(wait: SessionLinkWait?) {
        switch wait {
        case .notRunning?:
            self.init(symbol: "terminal", word: String(localized: "trace.link.notRunning", defaultValue: "Not running", bundle: .module), tint: .traceSecondary)
        case .asleep?:
            self.init(symbol: "moon", word: String(localized: "trace.link.asleep", defaultValue: "Asleep", bundle: .module), tint: .traceSecondary)
        case .atQuestion?:
            self.init(symbol: "questionmark.circle", word: String(localized: "trace.hub.state.awaitingAnswer", defaultValue: "Awaiting answer", bundle: .module), tint: .traceSecondary)
            detail = String(localized: "trace.hub.state.dialogHoldsMessages", defaultValue: "Messages wait until the terminal's question or approval is resolved.", bundle: .module)
        case nil:
            self.init(symbol: "questionmark.circle", word: String(localized: "trace.agentStatus.unknown", defaultValue: "Unknown", bundle: .module), tint: .traceSecondary)
        }
    }


}

/// How long a member has waited, in the fewest words: "<1 min", "12 min", "1 h 15 min", "2 d".
enum HubStoppedDuration {
    /// A duration in seconds, said in minutes, hours or days.
    static func text(_ seconds: TimeInterval) -> String {
        let minutes = Int(max(0, seconds) / 60)
        if minutes < 1 {
            return String(localized: "trace.hub.idle.underAMinute", defaultValue: "<1 min", bundle: .module)
        }
        if minutes < 60 {
            return String.localizedStringWithFormat(String(localized: "trace.hub.idle.minutes", defaultValue: "%lld min", bundle: .module), Int64(minutes))
        }
        let hours = minutes / 60
        if hours < 24 {
            let rest = minutes % 60
            return rest == 0
                ? String.localizedStringWithFormat(String(localized: "trace.hub.idle.hours", defaultValue: "%lld h", bundle: .module), Int64(hours))
                : String.localizedStringWithFormat(String(localized: "trace.hub.idle.hoursMinutes", defaultValue: "%1$lld h %2$lld min", bundle: .module), Int64(hours), Int64(rest))
        }
        return String.localizedStringWithFormat(String(localized: "trace.hub.idle.days", defaultValue: "%lld d", bundle: .module), Int64(hours / 24))
    }
}
