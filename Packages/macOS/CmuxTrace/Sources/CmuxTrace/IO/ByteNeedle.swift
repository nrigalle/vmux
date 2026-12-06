internal import Darwin

/// A byte pattern searched with `memmem`, used to reject JSON lines before decoding them.
///
/// Compact JSON writers (Claude Code, Codex) never put spaces around `:`, so a needle such as
/// `"type":"assistant"` finds every line of that type. An escaped copy of the same text inside a
/// string value reads `\"type\":\"assistant\"` and does not match. A hit only means "worth decoding":
/// the decoded value remains the source of truth.
struct ByteNeedle: Sendable {
    private let bytes: [UInt8]

    init(_ text: String) {
        bytes = Array(text.utf8)
    }

    /// Whether the pattern occurs anywhere in `buffer`.
    func occurs(in buffer: UnsafeRawBufferPointer) -> Bool {
        guard !bytes.isEmpty, let base = buffer.baseAddress, buffer.count >= bytes.count else { return false }
        return bytes.withUnsafeBytes { needle in
            memmem(base, buffer.count, needle.baseAddress, needle.count) != nil
        }
    }

    /// Whether the pattern occurs within the first `limit` bytes of `buffer`.
    func occurs(in buffer: UnsafeRawBufferPointer, within limit: Int) -> Bool {
        occurs(in: UnsafeRawBufferPointer(rebasing: buffer.prefix(limit)))
    }
}
