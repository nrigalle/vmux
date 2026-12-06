import Foundation

extension SessionIndex {
    /// A file to read, with the state to continue from.
    private enum ScanJob: Sendable {
        case claude(TranscriptDiscovery.ClaudeFile, FileStamp, IndexedFile<ClaudeTranscriptState>?)
        case codex(String, FileStamp, IndexedFile<CodexRolloutState>?)
    }

    /// The outcome of reading one file.
    private enum ScanResult: Sendable {
        case claude(String, ClaudeIndexEntry)
        case codex(String, IndexedFile<CodexRolloutState>)
        /// The file vanished or could not be read; its entry is dropped until it reappears.
        case unreadable(SessionProvider, String)
    }

    /// Lists transcripts, drops vanished ones and folds every file whose stamp changed.
    /// - Returns: Whether the index changed.
    func performPass() async -> Bool {
        var changed = false
        let claudeFiles = discovery.claudeFiles(homes: configuration.claudeHomes)
        let codexPaths = configuration.codexHome.map(discovery.codexRollouts(home:)) ?? []

        let listedClaude = Set(claudeFiles.map(\.path))
        for path in claude.keys where !listedClaude.contains(path) {
            claude[path] = nil
            changed = true
        }
        let listedCodex = Set(codexPaths)
        for path in codex.keys where !listedCodex.contains(path) {
            codex[path] = nil
            changed = true
        }
        if let home = configuration.codexHome, refreshThreadNames(home: home) {
            changed = true
        }

        var jobs: [(modified: Date, job: ScanJob)] = []
        for file in claudeFiles {
            guard let stamp = FileStamp(path: file.path) else { continue }
            let previous = claude[file.path]?.file
            if previous?.stamp == stamp { continue }
            jobs.append((stamp.modified, .claude(file, stamp, previous)))
        }
        for path in codexPaths {
            guard let stamp = FileStamp(path: path) else { continue }
            let previous = codex[path]
            if previous?.stamp == stamp { continue }
            jobs.append((stamp.modified, .codex(path, stamp, previous)))
        }
        if changed { noteChanges() }
        guard !jobs.isEmpty else { return changed }

        jobs.sort { $0.modified > $1.modified }
        await run(jobs.map(\.job))
        return true
    }

    /// Reads files a few at a time off the actor, applying and publishing results as they arrive.
    private func run(_ jobs: [ScanJob]) async {
        let scanner = self.scanner
        let timeZone = configuration.timeZone
        await withTaskGroup(of: ScanResult.self) { group in
            var pending = jobs.makeIterator()
            for _ in 0..<maxConcurrentScans {
                guard let job = pending.next() else { break }
                group.addTask { Self.execute(job, scanner: scanner, timeZone: timeZone) }
            }
            for await result in group {
                apply(result)
                publish(force: false)
                if let job = pending.next() {
                    group.addTask { Self.execute(job, scanner: scanner, timeZone: timeZone) }
                }
            }
        }
    }

    private func apply(_ result: ScanResult) {
        switch result {
        case let .claude(path, entry):
            claude[path] = entry
        case let .codex(path, file):
            codex[path] = file
        case let .unreadable(provider, path):
            switch provider {
            case .claude: claude[path] = nil
            case .codex: codex[path] = nil
            }
        }
        noteChanges()
    }

    /// Re-reads Codex's thread names when their file changed.
    /// - Returns: Whether the names changed.
    private func refreshThreadNames(home: URL) -> Bool {
        let path = discovery.codexThreadNamesPath(home: home)
        let stamp = FileStamp(path: path)
        guard stamp != codexThreadNamesStamp else { return false }
        codexThreadNamesStamp = stamp
        codexThreadNames = stamp == nil ? [:] : CodexThreadNames().read(path: path)
        return true
    }

    /// Reads one file; runs on the concurrent pool, never on the actor.
    private static func execute(_ job: ScanJob, scanner: IncrementalFileScanner, timeZone: TimeZone) -> ScanResult {
        switch job {
        case let .claude(file, stamp, previous):
            let context = ClaudeTranscriptContext(timeZone: timeZone, fileCreated: stamp.created)
            let folder = ClaudeTranscriptFolder(context: context, fallbackDate: stamp.modified)
            guard let indexed = try? scanner.scan(path: file.path, stamp: stamp, previous: previous, folder: folder) else {
                return .unreadable(.claude, file.path)
            }
            return .claude(file.path, ClaudeIndexEntry(sessionID: file.sessionID, isSubagent: file.isSubagent, file: indexed))
        case let .codex(path, stamp, previous):
            let folder = CodexRolloutFolder(timeZone: timeZone, fallbackDate: stamp.modified)
            guard let indexed = try? scanner.scan(path: path, stamp: stamp, previous: previous, folder: folder) else {
                return .unreadable(.codex, path)
            }
            return .codex(path, indexed)
        }
    }
}
