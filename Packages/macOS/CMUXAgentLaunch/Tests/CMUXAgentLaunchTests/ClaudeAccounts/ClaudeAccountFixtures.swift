import Foundation

/// Real server captures of 12 Nov 2026 (step 0 of the account-switch plan), cut to the fields
/// the switch reads: no email, no token. Times are seconds since 1970 (UTC).
enum ClaudeAccountFixtures {
    // `rate_limit_event` lines of one haiku probe per login (step0/haiku-N.jsonl).
    /// Default login: allowed with a warning, 59 % of the week, resets 17 Nov 21:00.
    static let probeDefault = #"{"type":"rate_limit_event","rate_limit_info":{"status":"allowed_warning","resetsAt":1794949200,"rateLimitType":"seven_day","utilization":0.59,"overageStatus":"rejected","overageDisabledReason":"org_level_disabled","isUsingOverage":false,"unifiedWindows":{"seven_day":{"utilization":0.59,"resetsAt":1794949200,"status":"allowed"}},"overageEnabled":false},"uuid":"156a5ab8-efb5-4190-b489-3dfbd4a2d9db","session_id":"0211bc56-e211-40d2-a308-bd6530a2e065"}"#
    /// Slot 1: rejected, week used up, resets 15 Nov 03:00. No top-level utilization.
    static let probeSlot1 = #"{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":1794711600,"rateLimitType":"seven_day","overageStatus":"rejected","overageDisabledReason":"org_level_disabled","isUsingOverage":false,"unifiedWindows":{"seven_day":{"utilization":1,"resetsAt":1794711600,"status":"rejected","surpassedThreshold":1}}},"uuid":"58182f85-d460-4de3-9909-537009a87905","session_id":"42872222-1505-4647-824c-cfc3a48a8dbc"}"#
    /// Slot 2: rejected, resets 12 Nov 17:00.
    static let probeSlot2 = #"{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":1794502800,"rateLimitType":"seven_day","overageStatus":"rejected","overageDisabledReason":"org_level_disabled","isUsingOverage":false,"unifiedWindows":{"seven_day":{"utilization":1,"resetsAt":1794502800,"status":"rejected","surpassedThreshold":1}}},"uuid":"57d36714-a962-4f25-93fe-256446abe7f4","session_id":"498fcc98-14b1-49b3-9b24-55ef1185151e"}"#
    /// Slot 3: allowed, 0 %, resets 19 Nov 12:00.
    static let probeSlot3 = #"{"type":"rate_limit_event","rate_limit_info":{"status":"allowed","resetsAt":1795089600,"rateLimitType":"seven_day","overageStatus":"rejected","overageDisabledReason":"org_level_disabled","isUsingOverage":false,"unifiedWindows":{"seven_day":{"utilization":0,"resetsAt":1795089600,"status":"allowed"}}},"uuid":"073ee360-285f-4acf-96d8-97433d2a1358","session_id":"e2f7ef74-368b-4351-8bdb-1a64910ea080"}"#
    /// The `result` line of the rejected slot-1 probe (exit 1).
    static let probeSlot1Result = #"{"type":"result","subtype":"success","is_error":true,"result":"You've hit your weekly limit · resets Nov 15 at 3am (Europe/Lisbon)","api_error_status":429}"#

    /// The transcript record of the real weekly limit on slot 1 (session 6fdd5a56, 15:13:26).
    static let transcriptRealLimit = #"{"uuid":"b3af5b55-95a3-47c0-be52-b2931e47634c","timestamp":"2026-11-12T15:13:26.598Z","type":"assistant","isSidechain":false,"isApiErrorMessage":true,"error":"rate_limit","apiError":"usage_limit_reached","sessionId":"6fdd5a56-9455-4376-888b-f5e09774c0dc","quotaLimits":{"status":"rejected","resetsAt":1794711600,"unifiedRateLimitFallbackAvailable":false,"rateLimitType":"seven_day","overageStatus":"rejected","overageDisabledReason":"org_level_disabled","upgradePaths":["overage"],"isUsingOverage":false},"apiErrorParams":{"rate_limit_info":{"status":"rejected","resetsAt":1794711600,"rateLimitType":"seven_day","overageStatus":"rejected","overageDisabledReason":"org_level_disabled","isUsingOverage":false}}}"#
    /// The user prompt before it, and a later normal reply (after the resume on slot 3).
    static let transcriptUserPrompt = #"{"uuid":"1d0c4c77-0000-4000-8000-000000000001","timestamp":"2026-11-12T15:13:26.000Z","type":"user","isSidechain":false}"#
    static let transcriptLaterReply = #"{"uuid":"9a9f3f9c-d2b7-4c48-b353-07ab4045187b","timestamp":"2026-11-12T15:15:04.249Z","type":"assistant","isSidechain":false}"#

    // Shapes NOT captured (no such event was available on 12 Nov): assumed from Claude's
    // `StopFailure` error values. They must never move a session (amendment A).
    /// A burst 429: `rate_limit` without a rejected quota.
    static let transcriptBurst429 = #"{"uuid":"aaaaaaaa-0000-4000-8000-000000000429","timestamp":"2026-11-12T16:00:00.000Z","type":"assistant","isSidechain":false,"isApiErrorMessage":true,"error":"rate_limit","quotaLimits":{"status":"allowed","resetsAt":1794949200,"rateLimitType":"seven_day"}}"#
    /// An overloaded server.
    static let transcriptOverloaded = #"{"uuid":"aaaaaaaa-0000-4000-8000-000000000529","timestamp":"2026-11-12T16:00:00.000Z","type":"assistant","isSidechain":false,"isApiErrorMessage":true,"error":"overloaded"}"#
    /// A model-specific weekly limit (shape assumed: same record, another limit type).
    static let transcriptModelLimit = #"{"uuid":"aaaaaaaa-0000-4000-8000-0000000000ff","timestamp":"2026-11-12T16:00:00.000Z","type":"assistant","isSidechain":false,"isApiErrorMessage":true,"error":"rate_limit","quotaLimits":{"status":"rejected","resetsAt":1794949200,"rateLimitType":"seven_day_opus"}}"#
    /// A dead login.
    static let transcriptLoginDead = #"{"uuid":"aaaaaaaa-0000-4000-8000-000000000401","timestamp":"2026-11-12T16:00:00.000Z","type":"assistant","isSidechain":false,"isApiErrorMessage":true,"error":"authentication_failed"}"#
    /// A subagent's limit record: not the session's own turn.
    static let transcriptSidechainLimit = #"{"uuid":"aaaaaaaa-0000-4000-8000-0000000000sc","timestamp":"2026-11-12T16:00:00.000Z","type":"assistant","isSidechain":true,"isApiErrorMessage":true,"error":"rate_limit","quotaLimits":{"status":"rejected","resetsAt":1794949200,"rateLimitType":"seven_day"}}"#

    /// Reset times of the captures, for readable assertions.
    static let resetDefault: Double = 1_794_949_200
    static let resetSlot1: Double = 1_794_711_600
    static let resetSlot2: Double = 1_794_502_800
    static let resetSlot3: Double = 1_795_089_600
    /// 12 Nov 2026 15:20 UTC, just after the captures.
    static let captureTime: Double = 1_794_496_800
}
