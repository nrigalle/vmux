/// Brings an ``IndexedFile`` up to date: reads only appended bytes when the file grew in place,
/// and rescans from the start when it was replaced, truncated or rewritten.
struct IncrementalFileScanner: Sendable {
    let reader: JSONLReader

    init(reader: JSONLReader = JSONLReader()) {
        self.reader = reader
    }

    /// Returns `previous` updated with every complete line up to `stamp.size`.
    /// - Parameters:
    ///   - path: File to read.
    ///   - stamp: Stamp taken just before reading; lines appended after it wait for the next scan.
    ///   - previous: The file's last indexed state, or nil for a file never read.
    ///   - folder: Folds lines into the provider state.
    /// - Throws: ``JSONLReader/ReadError`` when the file cannot be read.
    func scan<Folder: TranscriptLineFolding>(
        path: String,
        stamp: FileStamp,
        previous: IndexedFile<Folder.State>?,
        folder: Folder
    ) throws -> IndexedFile<Folder.State> {
        if let previous, previous.stamp.admitsAppend(stamp), headMatches(previous, path: path) {
            var file = previous
            file.stamp = stamp
            guard stamp.size > previous.resumeOffset else { return file }
            let outcome = try reader.forEachLine(path: path, from: previous.resumeOffset, to: stamp.size) { line in
                folder.fold(line, into: &file.state)
            }
            folder.noteSkippedLines(outcome.oversizedLines, in: &file.state)
            file.resumeOffset = outcome.resumeOffset
            if file.headLength < IndexedFile<Folder.State>.headSampleLength, stamp.size > UInt64(file.headLength) {
                file.headLength = Int(min(stamp.size, UInt64(IndexedFile<Folder.State>.headSampleLength)))
                file.headDigest = reader.headDigest(path: path, byteCount: file.headLength)
            }
            return file
        }

        var state = folder.initialState()
        let outcome = try reader.forEachLine(path: path, from: 0, to: stamp.size) { line in
            folder.fold(line, into: &state)
        }
        folder.noteSkippedLines(outcome.oversizedLines, in: &state)
        let headLength = Int(min(stamp.size, UInt64(IndexedFile<Folder.State>.headSampleLength)))
        return IndexedFile(
            stamp: stamp,
            resumeOffset: outcome.resumeOffset,
            headLength: headLength,
            headDigest: reader.headDigest(path: path, byteCount: headLength),
            state: state
        )
    }

    private func headMatches<State>(_ file: IndexedFile<State>, path: String) -> Bool {
        guard file.headLength > 0 else { return true }
        return reader.headDigest(path: path, byteCount: file.headLength) == file.headDigest
    }
}
