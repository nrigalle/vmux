/// The kind of a Codex rollout line, read from the envelope `type` Codex writes right after the timestamp.
///
/// The first bytes of a line tell what it is, so compaction snapshots (often megabytes, most of a
/// rollout's size) and world-state records are classified without decoding. A line whose head names no
/// known type is searched in full, so a writer that reorders keys degrades speed, not correctness.
enum CodexEnvelope {
    /// `session_meta`: the thread's id, origin and folder.
    case sessionMeta
    /// `turn_context`: the model and folder the following requests run with.
    case turnContext
    /// `event_msg`: token counts, messages and completed items.
    case event
    /// `response_item`: what the model sent and received, tool calls and their outputs included.
    case responseItem
    /// A record no reader here uses, such as a compaction snapshot.
    case other

    /// Bytes searched for the envelope type before falling back to the whole line.
    private static let window = 256

    /// Known envelope types; the unused ones are listed so their bulky lines never get a full search.
    private static let needles: [(ByteNeedle, CodexEnvelope)] = [
        (ByteNeedle(#""type":"compacted""#), .other),
        (ByteNeedle(#""type":"response_item""#), .responseItem),
        (ByteNeedle(#""type":"token_usage_record""#), .other),
        (ByteNeedle(#""type":"world_state""#), .other),
        (ByteNeedle(#""type":"inter_agent_communication_metadata""#), .other),
        (ByteNeedle(#""type":"event_msg""#), .event),
        (ByteNeedle(#""type":"turn_context""#), .turnContext),
        (ByteNeedle(#""type":"session_meta""#), .sessionMeta),
    ]

    /// Classifies one complete rollout line.
    init(of line: UnsafeRawBufferPointer) {
        for (needle, envelope) in Self.needles where needle.occurs(in: line, within: Self.window) {
            self = envelope
            return
        }
        for (needle, envelope) in Self.needles where needle.occurs(in: line) {
            self = envelope
            return
        }
        self = .other
    }
}
