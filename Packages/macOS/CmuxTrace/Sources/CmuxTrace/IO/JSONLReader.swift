internal import Darwin

/// Streams newline-terminated records from a file in fixed-size chunks.
///
/// Memory stays bounded by one chunk plus the longest line kept (``maxLineBytes``); a longer line is
/// skipped and counted. Bytes after the last newline are never handed out: a record still being written
/// is picked up by the next read, which resumes at ``Outcome/resumeOffset``.
struct JSONLReader: Sendable {
    /// Result of one pass over a byte range.
    struct Outcome: Sendable, Equatable {
        /// Offset just past the last newline consumed; where the next pass must start.
        let resumeOffset: UInt64
        /// Lines skipped because they exceeded ``JSONLReader/maxLineBytes``.
        let oversizedLines: Int
    }

    /// A read failure, carrying the POSIX error number.
    struct ReadError: Error, Sendable, Equatable {
        let path: String
        let errorNumber: Int32
    }

    /// Bytes read per system call.
    let chunkSize: Int
    /// Longest line handed to the caller; longer lines are skipped.
    let maxLineBytes: Int

    init(chunkSize: Int = 1 << 20, maxLineBytes: Int = 16 << 20) {
        self.chunkSize = chunkSize
        self.maxLineBytes = maxLineBytes
    }

    /// Calls `body` with every complete, non-empty line in `[offset, end)`.
    ///
    /// The buffer passed to `body` is only valid during the call.
    /// - Parameters:
    ///   - path: File to read.
    ///   - offset: First byte to read; must be a line start unless `skipsLeadingPartialLine` is set.
    ///   - end: Byte to stop at, usually the size observed before reading.
    ///   - skipsLeadingPartialLine: Discard bytes up to the first newline (tail reads that start mid-line).
    ///   - body: Receives each line without its newline.
    /// - Returns: Where the next pass must resume and how many lines were skipped.
    /// - Throws: ``ReadError`` when the file cannot be opened or read, or any error thrown by `body`.
    func forEachLine(
        path: String,
        from offset: UInt64,
        to end: UInt64,
        skipsLeadingPartialLine: Bool = false,
        _ body: (UnsafeRawBufferPointer) throws -> Void
    ) throws -> Outcome {
        let descriptor = open(path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { throw ReadError(path: path, errorNumber: errno) }
        defer { close(descriptor) }

        var chunk = [UInt8](repeating: 0, count: chunkSize)
        var carry: [UInt8] = []
        var discarding = skipsLeadingPartialLine && offset > 0
        var position = offset
        var resume = offset
        var oversized = 0

        while position < end {
            let wanted = Int(min(UInt64(chunkSize), end - position))
            let count = chunk.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, wanted, off_t(position)) }
            if count < 0 {
                if errno == EINTR { continue }
                throw ReadError(path: path, errorNumber: errno)
            }
            if count == 0 { break }

            try chunk.withUnsafeBytes { raw in
                let bytes = UnsafeRawBufferPointer(rebasing: raw.prefix(count))
                guard let base = bytes.baseAddress else { return }
                var cursor = 0
                while cursor < count {
                    guard let newline = memchr(base + cursor, 0x0A, count - cursor) else {
                        if !discarding {
                            if carry.count + (count - cursor) > maxLineBytes {
                                discarding = true
                                oversized += 1
                                carry = []
                            } else {
                                carry.append(contentsOf: bytes[cursor..<count])
                            }
                        }
                        break
                    }
                    let lineEnd = base.distance(to: newline)
                    if discarding {
                        discarding = false
                    } else if carry.isEmpty {
                        if lineEnd > cursor {
                            try body(UnsafeRawBufferPointer(rebasing: bytes[cursor..<lineEnd]))
                        }
                    } else if carry.count + (lineEnd - cursor) > maxLineBytes {
                        oversized += 1
                        carry = []
                    } else {
                        carry.append(contentsOf: bytes[cursor..<lineEnd])
                        try carry.withUnsafeBytes { try body($0) }
                        if carry.capacity > chunkSize {
                            carry = []
                        } else {
                            carry.removeAll(keepingCapacity: true)
                        }
                    }
                    cursor = lineEnd + 1
                    resume = position + UInt64(cursor)
                }
            }
            position += UInt64(count)
        }
        return Outcome(resumeOffset: resume, oversizedLines: oversized)
    }

    /// FNV-1a digest of the first `byteCount` bytes, or nil when the file is shorter or unreadable.
    ///
    /// Stored with an index entry so an in-place rewrite that keeps growing the file is still detected.
    func headDigest(path: String, byteCount: Int) -> UInt64? {
        guard byteCount > 0 else { return nil }
        let descriptor = open(path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var buffer = [UInt8](repeating: 0, count: byteCount)
        let count = buffer.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, byteCount, 0) }
        guard count == byteCount else { return nil }
        var hash = FNV1aHash()
        buffer.withUnsafeBytes { hash.combine($0) }
        return hash.value
    }
}
