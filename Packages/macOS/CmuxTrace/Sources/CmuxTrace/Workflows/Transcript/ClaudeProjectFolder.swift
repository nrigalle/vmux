/// Where Claude Code keeps the transcripts of sessions started in a folder: `projects/<name>/<session>.jsonl`.
public struct ClaudeProjectFolder: Sendable, Hashable {
    /// The folder name: the working directory with every UTF-16 unit other than an ASCII letter or digit
    /// turned into `-`, exactly as Claude Code encodes it.
    public let name: String

    /// The project folder of sessions started in `workingDirectory`.
    public init(workingDirectory: String) {
        let units = workingDirectory.utf16.map { unit -> UInt16 in
            let isLetter = (unit >= 0x41 && unit <= 0x5A) || (unit >= 0x61 && unit <= 0x7A)
            let isDigit = unit >= 0x30 && unit <= 0x39
            return isLetter || isDigit ? unit : 0x2D
        }
        name = String(decoding: units, as: UTF16.self)
    }
}
