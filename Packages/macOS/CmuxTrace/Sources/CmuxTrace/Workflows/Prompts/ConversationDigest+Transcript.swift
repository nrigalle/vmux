/// Digesting a transcript file directly.
extension ConversationDigest {
    /// Bytes read from the end of a transcript: enough for ``maxLines`` lines of ordinary size.
    public static let tailBytes: UInt64 = 1 << 20

    /// The digest of the last megabyte of a Claude transcript or a Codex rollout (`rollout-*.jsonl`),
    /// its first partial line dropped; empty when the file is missing or unreadable.
    public func digest(ofTranscriptAt path: String) -> String {
        guard let size = FileStamp(path: path)?.size else { return "" }
        var lines: [String] = []
        let start = size > Self.tailBytes ? size - Self.tailBytes : 0
        _ = try? JSONLReader().forEachLine(path: path, from: start, to: size, skipsLeadingPartialLine: true) { line in
            lines.append(String(decoding: line, as: UTF8.self))
        }
        let isRollout = path.split(separator: "/").last?.hasPrefix("rollout-") == true
        return isRollout ? digest(ofRollout: lines) : digest(of: lines)
    }
}
