import Foundation

/// Reads the human-readable conversation of a session: typed prompts and assistant text, no tools.
///
/// Streams the file, so memory is bounded by the kept turns: the latest ``maxTurns`` turns, each cut at
/// ``maxCharactersPerTurn`` UTF-16 units. Consecutive assistant blocks of one reply are merged, and a
/// prompt recorded twice in a row (Codex writes both formats during transitions) is kept once.
public struct ConversationReader: Sendable {
    /// A conversation and whether older turns or long texts were left out.
    public struct Excerpt: Sendable, Hashable {
        /// Turns, oldest first.
        public let turns: [ConversationTurn]
        /// Whether turns were dropped or cut.
        public let isTruncated: Bool
    }

    private static let needles = [
        ByteNeedle(#""type":"user""#),
        ByteNeedle(#""type":"assistant""#),
        ByteNeedle(#""type":"user_message""#),
        ByteNeedle(#""type":"agent_message""#),
        ByteNeedle(#""type":"UserMessage""#),
        ByteNeedle(#""type":"AgentMessage""#),
    ]
    private static let compactedNeedle = ByteNeedle(#""type":"compacted""#)

    /// Most recent turns kept.
    public let maxTurns: Int
    /// Longest text kept per turn, in UTF-16 units.
    public let maxCharactersPerTurn: Int

    /// Creates a reader.
    public init(maxTurns: Int = 2_000, maxCharactersPerTurn: Int = 64_000) {
        self.maxTurns = maxTurns
        self.maxCharactersPerTurn = maxCharactersPerTurn
    }

    /// Reads the conversation in `path`.
    /// - Throws: ``JSONLReader/ReadError`` when the file cannot be read.
    public func read(path: String) throws -> Excerpt {
        guard let stamp = FileStamp(path: path) else {
            throw JSONLReader.ReadError(path: path, errorNumber: ENOENT)
        }
        let decoder = JSONDecoder()
        let injected = PromptText()
        var turns: [ConversationTurn] = []
        var dropped = false
        _ = try JSONLReader().forEachLine(path: path, from: 0, to: stamp.size) { line in
            guard !Self.compactedNeedle.occurs(in: line, within: 256),
                  Self.needles.contains(where: { $0.occurs(in: line) }),
                  let base = line.baseAddress
            else { return }
            let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
            guard let record = try? decoder.decode(ConversationChatRecord.self, from: data),
                  let role = record.role,
                  let raw = record.text?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty
            else { return }
            if role == .user, injected.isInjected(raw) { return }

            if let last = turns.last, last.role == role {
                if role == .assistant {
                    turns[turns.count - 1] = ConversationTurn(role: role, text: cut(last.text + "\n\n" + raw, dropped: &dropped))
                    return
                }
                if last.text == raw { return }
            }
            turns.append(ConversationTurn(role: role, text: cut(raw, dropped: &dropped)))
            if turns.count > maxTurns * 2 {
                turns.removeFirst(turns.count - maxTurns)
                dropped = true
            }
        }
        if turns.count > maxTurns {
            turns.removeFirst(turns.count - maxTurns)
            dropped = true
        }
        return Excerpt(turns: turns, isTruncated: dropped)
    }

    /// `text` cut to ``maxCharactersPerTurn`` UTF-16 units on a scalar boundary.
    private func cut(_ text: String, dropped: inout Bool) -> String {
        guard text.utf16.count > maxCharactersPerTurn else { return text }
        dropped = true
        let scalars = text.unicodeScalars
        var length = 0
        var end = scalars.endIndex
        for index in scalars.indices {
            let width = scalars[index].utf16.count
            if length + width > maxCharactersPerTurn {
                end = index
                break
            }
            length += width
        }
        return String(scalars[..<end]) + "…"
    }
}
