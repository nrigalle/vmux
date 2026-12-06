internal import CoreServices
public import Foundation

/// Signals that a transcript changed somewhere below the watched folders.
///
/// Wraps an FSEvents stream with file-level events, keeps only `.jsonl` paths (Codex also writes
/// SQLite logs and Claude Code memory files next to transcripts), and coalesces bursts: consumers get
/// at most one pending signal and re-scan, since the index cheaply finds what changed.
public final class TranscriptChangeWatcher: @unchecked Sendable {
    // Safety: `stream` is created and torn down only in `start()`, `stop()` and `deinit`, which callers
    // must not race; FSEvents delivers callbacks on `queue`, and the continuation is thread-safe.

    private let paths: [String]
    private let latency: TimeInterval
    private let queue = DispatchQueue(label: "cmux.trace.transcript-watcher", qos: .utility)
    private let continuation: AsyncStream<Void>.Continuation
    private var stream: FSEventStreamRef?

    /// Change signals, at most one buffered.
    public let changes: AsyncStream<Void>

    /// Creates a stopped watcher.
    /// - Parameters:
    ///   - folders: Folder trees to watch; missing folders are watched once they appear.
    ///   - latency: Seconds FSEvents waits to coalesce events.
    public init(folders: [URL], latency: TimeInterval = 0.3) {
        paths = folders.map(\.path)
        self.latency = latency
        (changes, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    deinit {
        stop()
        continuation.finish()
    }

    /// Starts delivering signals; does nothing if already started.
    public func start() {
        guard stream == nil, !paths.isEmpty else { return }
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        // A C function pointer cannot capture; the watcher travels through `info`.
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<TranscriptChangeWatcher>.fromOpaque(info).takeUnretainedValue()
            let changed = unsafeBitCast(eventPaths, to: NSArray.self)
            for index in 0..<count where (changed[index] as? String)?.hasSuffix(".jsonl") == true {
                watcher.continuation.yield(())
                return
            }
        }
        let flags = UInt32(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot)
        guard let created = FSEventStreamCreate(
            nil,
            callback,
            &context,
            paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency,
            flags
        ) else { return }
        FSEventStreamSetDispatchQueue(created, queue)
        FSEventStreamStart(created)
        stream = created
    }

    /// Stops delivering signals; the watcher can be started again.
    public func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}
