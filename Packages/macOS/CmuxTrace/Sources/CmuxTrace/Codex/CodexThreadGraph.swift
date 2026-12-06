/// Groups rollout files into threads and finds the interactive root each thread bills to.
///
/// A thread may span several files (a resumed thread continues in a new file with the same id), and a
/// spawned subagent thread names its parent. A child's usage belongs to its topmost ancestor.
struct CodexThreadGraph: Sendable {
    /// One rollout file of a thread.
    struct Segment: Sendable {
        let path: String
        let file: IndexedFile<CodexRolloutState>
    }

    /// Deepest parent chain followed; guards against cycles in malformed metadata.
    private static let maxDepth = 64

    /// Files of each thread, by thread id.
    let segments: [String: [Segment]]
    /// Files whose `session_meta` has not been read, so they cannot be placed in a thread.
    let unplaced: [Segment]
    private let parents: [String: String]

    init(files: [String: IndexedFile<CodexRolloutState>]) {
        var segments: [String: [Segment]] = [:]
        var unplaced: [Segment] = []
        for (path, file) in files {
            if let threadID = file.state.threadID {
                segments[threadID, default: []].append(Segment(path: path, file: file))
            } else {
                unplaced.append(Segment(path: path, file: file))
            }
        }
        var parents: [String: String] = [:]
        for (threadID, parts) in segments {
            if let parent = parts.lazy.compactMap(\.file.state.parentThreadID).first, parent != threadID {
                parents[threadID] = parent
            }
        }
        self.segments = segments
        self.unplaced = unplaced
        self.parents = parents
    }

    /// The topmost known ancestor of `threadID`, itself when it has no known parent.
    func root(of threadID: String) -> String {
        var current = threadID
        for _ in 0..<Self.maxDepth {
            guard let parent = parents[current], segments[parent] != nil else { return current }
            current = parent
        }
        return current
    }

    /// Whether a thread is one a person started and can resume: an interactive source and no parent.
    func isInteractiveRoot(_ threadID: String) -> Bool {
        guard parents[threadID] == nil, let parts = segments[threadID] else { return false }
        return parts.contains { $0.file.state.source?.isInteractiveRoot == true }
    }
}
