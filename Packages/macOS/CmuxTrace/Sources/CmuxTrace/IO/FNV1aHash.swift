/// 64-bit FNV-1a, a stable hash for persisted fingerprints and deduplication keys.
///
/// Swift's `Hasher` is seeded per process, so it cannot be stored; this one is deterministic.
struct FNV1aHash: Sendable {
    private(set) var value: UInt64 = 0xcbf2_9ce4_8422_2325

    /// Mixes raw bytes into the hash.
    mutating func combine(_ bytes: UnsafeRawBufferPointer) {
        for byte in bytes {
            value ^= UInt64(byte)
            value &*= 0x0000_0100_0000_01b3
        }
    }

    /// Mixes a string's UTF-8 bytes into the hash.
    mutating func combine(_ text: String) {
        var copy = text
        copy.withUTF8 { combine(UnsafeRawBufferPointer($0)) }
    }

    /// Mixes a single separator byte, so `("ab", "c")` and `("a", "bc")` hash differently.
    mutating func combineSeparator() {
        withUnsafeBytes(of: UInt8(0)) { combine($0) }
    }
}
