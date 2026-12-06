/// A transcript file's fold state together with the position and identity it was read up to.
///
/// The head digest guards against a file rewritten in place with more bytes than before, which
/// the stamp alone would mistake for an append.
public struct IndexedFile<State: Sendable & Hashable & Codable>: Sendable, Hashable, Codable {
    /// Stamp observed when the file was last read.
    public var stamp: FileStamp
    /// Offset just past the last complete line folded into ``state``.
    public var resumeOffset: UInt64
    /// Number of leading bytes covered by ``headDigest``.
    public var headLength: Int
    /// Digest of the first ``headLength`` bytes when the file was first read.
    public var headDigest: UInt64?
    /// Everything folded from lines before ``resumeOffset``.
    public var state: State

    /// Bytes hashed into the head digest: enough to cover the first records of any transcript.
    static var headSampleLength: Int { 4_096 }
}
