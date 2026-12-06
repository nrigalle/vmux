/// Folds transcript lines, one at a time, into a provider-specific state.
///
/// Implementations decode only what their state needs and ignore every line they cannot parse:
/// agent CLIs change their record shapes between releases, and a bad line must never stop a scan.
protocol TranscriptLineFolding {
    associatedtype State: Sendable & Hashable & Codable

    /// The state of a file with no lines read yet.
    func initialState() -> State

    /// Folds one complete line (without its newline) into `state`.
    func fold(_ line: UnsafeRawBufferPointer, into state: inout State)

    /// Records lines the reader had to skip because they were too long.
    func noteSkippedLines(_ count: Int, in state: inout State)
}
