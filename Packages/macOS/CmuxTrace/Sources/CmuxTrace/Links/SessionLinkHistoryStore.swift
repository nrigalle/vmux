import Foundation

/// Each team's history, kept for good (plan point 6): one JSON Lines file per team, named by
/// its id, in a folder of the app's own. A message is appended once it is settled (sent or
/// cancelled) and the team each time its members, seats or state change; nothing is pruned,
/// nothing is dropped when the team ends. The live links file keeps its window of recent posts
/// for speed; this is where everything older is found again.
///
/// Every read and write runs on this actor, off the main thread. ``TraceLinksModel`` hands it
/// its work through one stream, so the work is done in the order it was asked.
actor SessionLinkHistoryStore {
    /// What the model asks, in the order it asks it.
    enum Work: Sendable {
        /// Appends lines, by team, each team's in their order.
        case append([UUID: [SessionLinkHistoryLine]])
        /// At launch: brings the files up to the teams the links file holds (and, until that has
        /// worked once, to the copies earlier layouts left beside it), then answers with every team
        /// the folder holds, each with its whole log, and with what could not be written. The model
        /// notes what failed before it counts the history as read.
        case launch(teams: [SessionLink], done: @Sendable (_ known: [UUID: SessionLink], _ outcome: Outcome) -> Void)
        /// Answers once everything asked before it is done.
        case flush(CheckedContinuation<Void, Never>)
    }

    /// The folder of the files.
    let folder: URL
    /// The live links file: its copies set aside by earlier layouts (`<name>.v<N>-<time>.json`)
    /// hold teams that file no longer has.
    let linksFile: URL?

    init(folder: URL, linksFile: URL?) {
        self.folder = folder
        self.linksFile = linksFile
    }

    /// What one piece of work wrote and left unwritten, by team, and why it failed in words for
    /// the person (nil when everything was written). The model keeps what failed in the live
    /// file and hands it over again with its next change.
    struct Outcome: Sendable {
        var written: [UUID: [SessionLinkHistoryLine]] = [:]
        var failed: [UUID: [SessionLinkHistoryLine]] = [:]
        var failure: String?
    }

    /// Does one piece of work.
    func perform(_ work: Work) -> Outcome {
        switch work {
        case let .append(lines):
            return write(lines)
        case let .launch(teams, done):
            let (known, outcome) = launch(teams)
            done(known, outcome)
            return Outcome()
        case let .flush(done):
            done.resume()
            return Outcome()
        }
    }

    // MARK: Files

    /// The file of one team.
    func file(of team: UUID) -> URL {
        folder.appendingPathComponent(team.uuidString + ".jsonl")
    }

    /// Appends lines to their teams' files, making the folder and a file the first time. Each
    /// team's file is written on its own: one that fails leaves the others written.
    private func write(_ lines: [UUID: [SessionLinkHistoryLine]]) -> Outcome {
        var outcome = Outcome()
        guard lines.contains(where: { !$0.value.isEmpty }) else { return outcome }
        // One object per line: no pretty printing, and a newline inside a text is escaped.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let made = Result { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        for (team, teamLines) in lines where !teamLines.isEmpty {
            do {
                try made.get()
                var data = Data()
                for line in teamLines {
                    data.append(try encoder.encode(line))
                    data.append(0x0A)
                }
                try append(data, to: file(of: team))
                outcome.written[team] = teamLines
            } catch {
                outcome.failed[team] = teamLines
                outcome.failure = "The team history could not be written. \(error.localizedDescription)"
            }
        }
        return outcome
    }

    /// Appends bytes at the end of a file, made when it is not there. A last line a crash cut
    /// short (no newline at the end) is ended first, so the new lines are read on their own and
    /// only the cut one is skipped.
    private func append(_ data: Data, to url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else {
            try data.write(to: url, options: .atomic)
            return
        }
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        var bytes = data
        if end > 0 {
            try handle.seek(toOffset: end - 1)
            if try handle.read(upToCount: 1) != Data([0x0A]) { bytes.insert(0x0A, at: 0) }
            try handle.seekToEnd()
        }
        try handle.write(contentsOf: bytes)
    }

    /// Every team the folder holds, by id.
    func readAll() -> [UUID: SessionLink] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [:] }
        var teams: [UUID: SessionLink] = [:]
        for name in names where name.hasSuffix(".jsonl") {
            guard let id = UUID(uuidString: String(name.dropLast(".jsonl".count))), let team = read(file(of: id)) else { continue }
            teams[id] = team
        }
        return teams
    }

    /// A team as its file tells it: its last line of the team, with each entry once, in its
    /// last version, oldest first. A line that cannot be read (one cut by a crash) is skipped;
    /// nil for a file without a line of the team.
    func read(_ url: URL) -> SessionLink? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        var header: SessionLink?
        var order: [String] = []
        var messages: [String: SessionLinkMessage] = [:]
        for line in data.split(separator: 0x0A) where !line.isEmpty {
            guard let entry = try? decoder.decode(SessionLinkHistoryLine.self, from: Data(line)) else { continue }
            if let team = entry.team { header = team }
            if let message = entry.message, messages.updateValue(message, forKey: message.id) == nil {
                order.append(message.id)
            }
        }
        guard var team = header else { return nil }
        // A file gets an entry when it settles, which is not always the order of their times.
        team.log = SessionLinkChat.inTimeOrder(order.compactMap { messages[$0] })
        return team
    }

    // MARK: Launch

    /// Brings the files up to `teams` and reads them all. Until that import once wrote everything
    /// (``importedMarker``), the teams of the copies earlier layouts left come first: ended
    /// teams survive only there. Taking them again is harmless: only what a file lacks is written.
    private func launch(_ teams: [SessionLink]) -> (known: [UUID: SessionLink], outcome: Outcome) {
        let marker = folder.appendingPathComponent(Self.importedMarker)
        let isFirst = !FileManager.default.fileExists(atPath: marker.path)
        var known = readAll()
        var lines: [UUID: [SessionLinkHistoryLine]] = [:]
        // A team that only an earlier layout's copy holds has ended (a team leaves the links file
        // when it ends). What was still on its way in that copy was dropped at its end: it is
        // kept as cancelled, not left out.
        let live = Set(teams.map(\.id))
        // The copies, oldest first, folded into each team's newest state they hold: a later
        // copy wins for what both hold, an earlier one keeps what the later dropped.
        var copied: [UUID: SessionLink] = [:]
        for copy in isFirst ? olderCopies() : [] {
            var team = copy
            if !live.contains(team.id), team.state != .ended { team.end() }
            copied[team.id] = Self.applying(Self.missing(from: copied[team.id], in: team), to: copied[team.id])
        }
        for (id, team) in copied {
            // A team the history already holds keeps its own state, which can be newer than any
            // copy (an import done again after one cut short): only the entries it lacks are added.
            let held = Set((known[id]?.log ?? []).map(\.id))
            let added = known[id] == nil ? Self.missing(from: nil, in: team)
                : Self.missing(from: known[id], in: team).filter { $0.message.map { !held.contains($0.id) } ?? false }
            guard !added.isEmpty else { continue }
            lines[id, default: []] += added
            known[id] = Self.applying(added, to: known[id])
        }
        for team in teams {
            let added = Self.missing(from: known[team.id], in: team)
            guard !added.isEmpty else { continue }
            lines[team.id, default: []] += added
            known[team.id] = Self.applying(added, to: known[team.id])
        }
        let outcome = write(lines)
        // Written only once the import wrote everything: an import cut short is done again at
        // the next launch.
        if isFirst, outcome.failed.isEmpty, (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil {
            FileManager.default.createFile(atPath: marker.path, contents: Data())
        }
        return (known, outcome)
    }

    /// The file whose presence says the copies of earlier layouts were all taken in.
    static let importedMarker = ".earlier-layouts-imported"

    /// The lines a team's file lacks: the team when it changed, and each settled entry it does
    /// not hold as it is. An entry still on its way is left for the model, which writes it once
    /// it settles.
    static func missing(from known: SessionLink?, in team: SessionLink) -> [SessionLinkHistoryLine] {
        var lines: [SessionLinkHistoryLine] = []
        let header = SessionLinkHistoryLine.header(of: team)
        if known.map(SessionLinkHistoryLine.header(of:)) != header { lines.append(SessionLinkHistoryLine(team: header)) }
        let held = Dictionary((known?.log ?? []).map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        for message in team.log where !message.isUnresolved && held[message.id] != message {
            lines.append(SessionLinkHistoryLine(message: message))
        }
        return lines
    }

    /// A team as its file holds it once `lines` are appended to it.
    static func applying(_ lines: [SessionLinkHistoryLine], to known: SessionLink?) -> SessionLink? {
        var team = known
        var log = known?.log ?? []
        var places = Dictionary(log.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { _, last in last })
        for line in lines {
            if let header = line.team { team = header }
            if let message = line.message {
                if let place = places[message.id] {
                    log[place] = message
                } else {
                    places[message.id] = log.count
                    log.append(message)
                }
            }
        }
        team?.log = SessionLinkChat.inTimeOrder(log)
        return team
    }

    /// The teams of the copies of the links file that earlier layouts left beside it, oldest copy
    /// first by the time in its name (`<name>.v<N>-<time>.json`), not by the name itself, where
    /// ".v14-" sorts before ".v8-". A copy that cannot be read is skipped.
    private func olderCopies() -> [SessionLink] {
        guard let linksFile else { return [] }
        let base = linksFile.deletingPathExtension().lastPathComponent + ".v"
        let directory = linksFile.deletingLastPathComponent()
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return [] }
        // The time, then the layout version, of a copy's name; 0 for a part that is not a number.
        func order(_ name: String) -> (Int, Int, String) {
            let parts = name.dropFirst(base.count).dropLast(".json".count).split(separator: "-", maxSplits: 1)
            return (parts.count == 2 ? Int(parts[1]) ?? 0 : 0, parts.first.flatMap { Int($0) } ?? 0, name)
        }
        var teams: [SessionLink] = []
        for name in names.filter({ $0.hasPrefix(base) && $0.hasSuffix(".json") }).sorted(by: { order($0) < order($1) }) {
            if case let .links(saved, _) = SessionLinkFile(url: directory.appendingPathComponent(name)).read() { teams += saved }
        }
        return teams
    }
}
