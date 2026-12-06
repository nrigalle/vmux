public import Foundation
public import Observation
import OSLog

/// The app's session links, shared by every window: what the link window creates, what the link
/// inspector shows, and what the app's delivery reads and updates.
@MainActor
@Observable
public final class TraceLinksModel {
    /// Synchronous authorization publication before a caller can observe a changed seat.
    @ObservationIgnored public var admissionStateWillChange: (@MainActor () -> Void)?
    @ObservationIgnored public var admissionStateDidChange: (@MainActor () -> Void)?

    /// Every link, ended ones included until the app quits, oldest first.
    public private(set) var links: [SessionLink] = [] {
        willSet { if Self.admissionChanged(links, newValue) { admissionStateWillChange?() } }
        didSet { if Self.admissionChanged(oldValue, links) { admissionStateDidChange?() } }
    }
    /// Message and read-mark changes do not invalidate a caller's unchanged authorization.
    private static func admissionChanged(_ before: [SessionLink], _ after: [SessionLink]) -> Bool {
        guard before.count == after.count else { return true }
        return zip(before, after).contains { left, right in
            left.id != right.id || left.members != right.members || left.ceo != right.ceo
                || left.hirePermissions != right.hirePermissions
        }
    }

    /// Why each member with a message waiting has not received it yet, by terminal; the app's
    /// delivery writes it, the inspector shows it.
    public private(set) var waits: [UUID: SessionLinkWait] = [:]

    /// Most settled posts of one link kept in the live file, the newest; see ``stored(_:)`` for
    /// what is kept on top of them. Nothing older is lost: each team's history file keeps
    /// every post for good (``history``).
    nonisolated static let storedLogLimit = 200

    /// Every team's history as its file held it at launch, by team, with its whole log: the
    /// teams that are gone from ``links`` (ended, from an earlier launch) and the posts of the
    /// others older than the live file keeps. Read once, off the main thread; empty until then
    /// and for a model without a history folder. See ``chat(of:)`` for a team's conversations.
    public private(set) var history: [UUID: SessionLink] = [:] {
        willSet { admissionStateWillChange?() }
        didSet { admissionStateDidChange?() }
    }
    /// Why the last write of the team history failed, nil when it worked.
    public private(set) var historyError: String?
    /// Where the history work goes, in order, to ``SessionLinkHistoryStore``; nil without a
    /// history folder.
    private let historyQueue: AsyncStream<SessionLinkHistoryStore.Work>.Continuation?

    /// How far a team's log was handed to its history: entries before `count` were looked at,
    /// the ones at `waiting` were still on their way then, and `header` is the team's last line.
    private struct HistoryMark {
        var count: Int
        var waiting: [Int]
        var header: SessionLink?
    }
    @ObservationIgnored private var historyMarks: [UUID: HistoryMark] = [:]
    /// What was handed to the history and is not written yet, by team: how many writes of each
    /// entry id, and of ``historyHeaderKey`` for the team's own line, are on their way. The live
    /// file keeps those entries whatever their age, and an ended team, until every write of them
    /// is over. Writes are counted, so an older line's write never stands for a newer one's.
    @ObservationIgnored private var unarchived: [UUID: [String: Int]] = [:]
    /// What a write could not take, by team, as the same keys: handed over again with the next
    /// change as the model holds it then, never as the line that failed, so a retry never writes
    /// an older version over a newer one.
    @ObservationIgnored private var historyRetries: [UUID: Set<String>] = [:]
    /// Whether the history read at launch is in; until then the live file drops nothing.
    @ObservationIgnored private var historyReady = false
    /// Stands for a team's own line among ``unarchived``'s entry ids (an entry id is 12 hex).
    nonisolated static let historyHeaderKey = "#team"
    /// The reading of the history at launch, until it is in ``history``.
    @ObservationIgnored private var historyLoading: Task<Void, Never>?
    /// A number per team that changes at each change of it or of its history: what the hub
    /// compares to skip a redraw, and what ``chat(of:)`` keys its cache by.
    @ObservationIgnored private var revisions: [UUID: Int] = [:]
    /// The last chat built for each team, with the revision it was built at.
    @ObservationIgnored private var chats: [UUID: (revision: Int, chat: SessionLinkChat)] = [:]

    /// The live file's saves that run off the main thread (read marks): the number of the last
    /// save asked, the number of the last one on disk, and whether one runs and another waits.
    /// A save on disk is never replaced by an older one: numbers only grow.
    @ObservationIgnored private var saveGeneration = 0
    @ObservationIgnored private var writtenGeneration = 0
    @ObservationIgnored private var backgroundSaveRunning = false
    @ObservationIgnored private var backgroundSaveAgain = false
    /// Who waits for the saves off the main thread to be done (``readMarksSaved()``).
    @ObservationIgnored private var backgroundSaveWaiters: [CheckedContinuation<Void, Never>] = []
    /// The interval of the save running off the main thread, for Instruments.
    @ObservationIgnored private var backgroundSaveInterval: OSSignpostIntervalState?
    /// The model's signposts (`links.chat`, `links.save`, `links.save.background`,
    /// `links.history`), under the hub's subsystem: see `HubSignposts`.
    private let signposter = OSSignposter(subsystem: "com.cmuxterm.app.trace", category: "Links")
    /// Why the last save of the links failed, nil when it worked. While set, the links on disk
    /// are older than the ones in memory, or what became of the older file could not be
    /// written down; either way no message is typed.
    public private(set) var storageError: String?

    /// A links file found at launch that this build could not read.
    public struct UnreadableFile: Sendable, Hashable {
        /// The file's name.
        public let name: String
        /// Whether it is the file earlier builds wrote, which this build only reads. It stays
        /// as it is and blocks nothing: teams are started and saved in this build's own file.
        public let isOlderFile: Bool
        /// The version of the layout it says it is written in, when a later build wrote it;
        /// nil for a file that is damaged.
        public let laterVersion: Int?
        /// The name of the copy of this build's own file, damaged, set aside beside it. Nil
        /// when there is no copy: an older file, a later build's file, or a damaged one that
        /// could not be copied. The file itself is then never written over in this run.
        public let copyName: String?
    }

    /// The links file found at launch when this build could not read it, nil otherwise. It
    /// stays for the whole run, unlike ``storageError``, which the next save that works
    /// clears: the links that file held are still not in the app, and the person must be able
    /// to learn why and where they are.
    public private(set) var unreadableFile: UnreadableFile?

    /// What each level may run when a member hires: the person's table, or the one this build
    /// was given (the lab's build runs small models). It is what the model enforces and what
    /// it tells the members that may hire.
    public let hiringRule: SessionLinkHiringRule
    private let now: () -> Date
    private let makeMessageID: () -> String
    /// Where links are kept between launches, nil to keep them in memory only.
    private let file: SessionLinkFile?
    /// Every file that names a team's members, read by ``team(ofMemberPanel:session:)``
    /// while the history is not read yet.
    @ObservationIgnored let memberRecordFiles: KnownMemberFiles
    /// The members those files name, read once when first needed.
    @ObservationIgnored var knownMembersOnDisk: [String: UUID]?
    /// Why nothing is saved for the rest of this run, in words for the person; nil while saving
    /// is allowed. Set when the file on disk holds the only copy of what it contains: a later
    /// build wrote it, or it could be neither read nor copied aside. Nothing is ever written
    /// over such a file, so no team is started and no message is typed until it is gone.
    private var fileProtection: String?
    /// The version of the layout the file on disk is written in, while that is an earlier one
    /// than this build writes; nil once a copy of that file is kept, and when there is none.
    /// The first save keeps the copy before it replaces the file, see
    /// ``SessionLinkFile/keepOlderLayout(_:now:)``.
    private var olderLayoutOnDisk: Int?
    /// What became of the file earlier builds wrote, until it is written down beside this
    /// build's file; nil when no older file is considered, and once the record is there. See
    /// ``SessionLinkOlderFileRecord``.
    private var olderFileRecordToKeep: SessionLinkOlderFileRecord?

    /// The folder holding each team's folder (N3); nil for a model without a file.
    public let teamFoldersRoot: URL?

    /// A team's folder, where its members write the plan, results and context files: one per
    /// team, in the app's own folder, never in the project. Created when missing.
    /// - Returns: Nil for a model without a file, or when it cannot be created.
    @discardableResult
    public func teamFolder(of linkID: UUID) -> URL? {
        try? prepareTeamFolder(of: linkID)
    }

    /// Makes a team's folder, or says why it cannot be: what a team's start and a relaunch of
    /// its members check first, so no agent is told a path it cannot use (turn 73). The hub
    /// shows the reason with Retry, which asks again.
    /// - Throws: ``SessionLinkError/refused(_:)`` with ``SessionLink/teamFolderReason(path:detail:)``,
    ///   also for a model that keeps no files.
    /// - Parameter name: Seeds a new README title; omitted when opening an existing team.
    @discardableResult
    public func prepareTeamFolder(of linkID: UUID, name: String? = nil) throws(SessionLinkError) -> URL {
        guard let root = teamFoldersRoot else {
            throw .refused(SessionLink.teamFolderReason(path: linkID.uuidString, detail: "this app keeps no team files"))
        }
        let folder = URL(fileURLWithPath: SessionLinkPrompt.teamFolder(root: root.path, linkID: linkID), isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let attributes = try FileManager.default.attributesOfItem(atPath: folder.path)
            // A redirected path must not expose another directory as the team's writable folder.
            guard attributes[.type] as? FileAttributeType == .typeDirectory else {
                throw CocoaError(.fileWriteNoPermission)
            }
            if let mode = (attributes[.posixPermissions] as? NSNumber)?.intValue, mode & 0o200 == 0 {
                // Grant only owner write on this directory, preserving every other permission bit.
                try FileManager.default.setAttributes([.posixPermissions: mode | 0o200], ofItemAtPath: folder.path)
            }
            if let name {
                let readme = folder.appendingPathComponent("README.md")
                let title = name.components(separatedBy: .newlines).joined(separator: " ")
                do {
                    // Exclusive creation leaves a CTO's record intact, including concurrent edits.
                    try Data("# \(title)\n".utf8).write(to: readme, options: .withoutOverwriting)
                } catch let error as CocoaError where error.code == .fileWriteFileExists {
                    // The existing record belongs to the team.
                }
            }
        } catch {
            throw .refused(SessionLink.teamFolderReason(path: folder.path, detail: error.localizedDescription))
        }
        return folder
    }

    /// Supplies the same kept path at launch, restore and compaction without changing provider rights.
    /// - Parameter linkID: The team whose folder is shared by its members.
    /// - Returns: A context line for the provider's non-human message path.
    /// - Throws: A folder error when the directory cannot be prepared.
    public func teamFolderContext(of linkID: UUID) throws(SessionLinkError) -> String {
        "Team folder: \(try prepareTeamFolder(of: linkID).path)"
    }

    /// Creates the model with the links left from the last launch.
    /// - Parameters:
    ///   - fileURL: This build's own file, nil to keep links in memory only. cmux restores
    ///     terminals with their ids, so members find their sessions again after a relaunch.
    ///   - olderFileURL: The file builds wrote before the teams had a file of their own. It
    ///     is only ever read, and at most once: while this build's file does not exist and
    ///     nothing says the older one was dealt with, its teams are moved into this build's
    ///     file. It is never written, moved or renamed, so a build that goes back to it finds
    ///     it as it left it. Left out of account without a file of this build's own, and when
    ///     both are the same file.
    ///   - hiringRule: What each level may run; the person's table unless a build has its own.
    ///   - now: The clock.
    ///   - makeMessageID: Short unique references for messages.
    ///   - teamFoldersRoot: Where each team's folder goes; by default "team-folders" beside
    ///     `fileURL`, the app's own support folder, never a project (N3). Nil without a file.
    ///   - historyFolder: Where each team's history file goes (``SessionLinkHistoryStore``),
    ///     one per build like the links file; nil keeps no history, as previews and tests do.
    ///     The first launch with a folder moves every post the links file and its copies of
    ///     earlier layouts hold into it.
    public init(
        fileURL: URL? = nil, olderFileURL: URL? = nil, hiringRule: SessionLinkHiringRule = .standard,
        now: @escaping () -> Date = { Date() }, makeMessageID: @escaping () -> String = TraceLinksModel.randomMessageID,
        teamFoldersRoot: URL? = nil, historyFolder: URL? = nil
    ) {
        self.teamFoldersRoot = teamFoldersRoot ?? fileURL.map { $0.deletingLastPathComponent().appendingPathComponent("team-folders", isDirectory: true) }
        self.hiringRule = hiringRule
        self.now = now
        self.makeMessageID = makeMessageID
        let historyStore = historyFolder.map { SessionLinkHistoryStore(folder: $0, linksFile: fileURL) }
        memberRecordFiles = KnownMemberFiles(linksFile: fileURL, olderFile: olderFileURL, historyFolder: historyFolder)
        let (historyWork, queue) = AsyncStream.makeStream(of: SessionLinkHistoryStore.Work.self)
        historyQueue = historyStore == nil ? nil : queue
        file = fileURL.map(SessionLinkFile.init(url:))
        if let historyStore {
            // One task takes the history's work in order, off the main thread, for the life of
            // the model: the stream ends with its last continuation.
            Task.detached(priority: .utility) { [weak self] in
                for await work in historyWork {
                    let outcome = await historyStore.perform(work)
                    await self?.noteHistoryWrite(outcome)
                }
            }
        }
        if let file { load(file, olderFileURL: olderFileURL) }
        startHistory()
    }

    /// Reads this build's file at launch, then the file earlier builds wrote when nothing says
    /// what became of it.
    private func load(_ file: SessionLinkFile, olderFileURL: URL?) {
        let ownFile = file.load(now: now())
        switch ownFile {
        case let .links(saved, version):
            links = Self.restored(saved)
            if version < SessionLinkDocument.currentVersion { olderLayoutOnDisk = version }
            if version < 16 { queueRoleReplacement(); persist() }
        case let .laterVersion(version):
            // Read as this build's layout and saved again it would lose what this build does
            // not know, and replaced by this build's links it would be lost whole: it stays.
            unreadableFile = UnreadableFile(name: file.url.lastPathComponent, isOlderFile: false, laterVersion: version, copyName: nil)
            fileProtection = Self.laterVersionMessage
            storageError = fileProtection
        case let .unreadable(backup):
            // The file is set aside, not overwritten blindly; the app starts without links.
            unreadableFile = UnreadableFile(name: file.url.lastPathComponent, isOlderFile: false, laterVersion: nil, copyName: backup?.lastPathComponent)
            if let backup {
                storageError = "The saved teams could not be read. They were kept as \(backup.lastPathComponent)."
            } else {
                fileProtection = Self.uncopiedFileMessage
                storageError = fileProtection
            }
        case .missing:
            break
        }

        // The file earlier builds wrote counts only until a record says what became of it.
        guard let olderFileURL, olderFileURL.standardizedFileURL != file.url.standardizedFileURL, !file.hasOlderFileRecord else { return }
        let olderFile = SessionLinkFile(url: olderFileURL)
        if case .missing = ownFile {
            takeTeams(from: olderFile)
        } else {
            // This build's file is there: whatever the older one held was taken or left
            // before. That is written down at once, so losing this build's file later does
            // not bring the older teams back.
            olderFileRecordToKeep = SessionLinkOlderFileRecord(outcome: .unrecorded, olderFile: olderFileURL.lastPathComponent, teams: 0, settledAt: now())
            keepOlderFileRecord()
        }
    }

    /// Moves the teams of the file earlier builds wrote into this build's own file, which is
    /// not there yet: they are read by the rules of a load (nothing typed goes back in line,
    /// no CEO is inferred, waiting messages get a reference of today's form, the rules of today
    /// are queued) and saved at once, whatever their number. That first save is the move. The
    /// older file is only read.
    ///
    /// When the save fails nothing half-made is left: the teams show from memory, nothing is
    /// typed, the next save that works makes the file, and a launch before that starts over
    /// from the older file. An older file that cannot be read is told to the person through
    /// ``unreadableFile`` and blocks nothing.
    private func takeTeams(from olderFile: SessionLinkFile) {
        let name = olderFile.url.lastPathComponent
        var outcome = SessionLinkOlderFileRecord.Outcome.absent
        switch olderFile.read() {
        case let .links(saved, _):
            links = Self.restored(saved)
            queueRoleReplacement()
            outcome = .moved
        case let .laterVersion(version):
            unreadableFile = UnreadableFile(name: name, isOlderFile: true, laterVersion: version, copyName: nil)
            outcome = .unreadable
        case .unreadable:
            unreadableFile = UnreadableFile(name: name, isOlderFile: true, laterVersion: nil, copyName: nil)
            outcome = .unreadable
        case .missing:
            break
        }
        // Written down by the first save of this build's file: the one below, or a later one.
        olderFileRecordToKeep = SessionLinkOlderFileRecord(outcome: outcome, olderFile: name, teams: links.count, settledAt: now())
        if outcome == .moved { persist() }
    }

    /// Writes down what became of the older file, once this build's own file exists. A failure
    /// is told through ``storageError`` and tried again at the next save. Meanwhile this
    /// build's file being there keeps the older one unread, and nothing is typed, see
    /// ``beginAttempt(_:in:typedText:)``.
    private func keepOlderFileRecord() {
        guard let file, var record = olderFileRecordToKeep else { return }
        record.settledAt = now()
        do {
            try file.keep(record)
            olderFileRecordToKeep = nil
        } catch {
            storageError = "What became of the teams of an earlier version could not be written down. \(error.localizedDescription)"
        }
    }

    // MARK: History (plan point 6)

    /// Starts each team's history where its log stands now, then asks the store to bring the
    /// files up to the teams and read them all back into ``history``.
    private func startHistory() {
        for link in links { historyMarks[link.id] = Self.historyMark(of: link) }
        guard let historyQueue else { return }
        let interval = signposter.beginInterval("links.history", id: signposter.makeSignpostID())
        // Asked before any change of a team can ask for a write, so the launch's lines never
        // land after a newer one.
        let (read, answer) = AsyncStream.makeStream(of: (known: [UUID: SessionLink], outcome: SessionLinkHistoryStore.Outcome).self)
        historyQueue.yield(.launch(teams: links, done: { known, outcome in
            answer.yield((known, outcome))
            answer.finish()
        }))
        historyLoading = Task { [weak self] in
            for await (known, outcome) in read {
                self?.signposter.endInterval("links.history", interval)
                self?.historyLoaded(known, outcome: outcome)
            }
        }
    }

    /// A team's log as handed to its history: everything so far, the entries on their way
    /// still to come, and the team itself.
    private static func historyMark(of link: SessionLink) -> HistoryMark {
        HistoryMark(count: link.log.count, waiting: link.log.indices.filter { link.log[$0].isUnresolved }, header: SessionLinkHistoryLine.header(of: link))
    }

    /// Takes the history read at launch: every team's chat is built again with it. What the
    /// launch could not write is noted first, so nothing it lacks leaves the live file. The
    /// launch's lines are not counted among the writes on their way, so what it wrote lowers
    /// no count. Internal for tests.
    func historyLoaded(_ known: [UUID: SessionLink], outcome: SessionLinkHistoryStore.Outcome) {
        for id in Set(known.keys).union(links.map(\.id)) { revisions[id, default: 0] += 1 }
        history = known
        for (team, lines) in outcome.failed { historyRetries[team, default: []].formUnion(Self.historyKeys(of: lines)) }
        if historyError != outcome.failure { historyError = outcome.failure }
        historyReady = true
        // An ended team leaves the live file once its history holds all of it.
        if links.contains(where: { $0.state == .ended }) { persist() }
    }

    /// Notes what a history write gave: each line's write is over, written or not; what was
    /// not written goes again with the next change. An ended team whose history holds all of it
    /// leaves the live file. A flush writes nothing and changes nothing. Internal for tests.
    func noteHistoryWrite(_ outcome: SessionLinkHistoryStore.Outcome) {
        guard !outcome.written.isEmpty || !outcome.failed.isEmpty else { return }
        for (team, lines) in outcome.written.merging(outcome.failed, uniquingKeysWith: +) {
            for key in Self.historyKeys(of: lines) {
                guard let count = unarchived[team]?[key] else { continue }
                unarchived[team]?[key] = count > 1 ? count - 1 : nil
            }
            if unarchived[team]?.isEmpty == true { unarchived[team] = nil }
        }
        for (team, lines) in outcome.failed { historyRetries[team, default: []].formUnion(Self.historyKeys(of: lines)) }
        if historyError != outcome.failure { historyError = outcome.failure }
        let endedSettled = outcome.written.keys.contains { unarchived[$0] == nil && historyRetries[$0] == nil && link($0)?.state == .ended }
        if endedSettled { persist() }
    }

    /// The ``unarchived`` keys of history lines, one per line: each entry's id,
    /// ``historyHeaderKey`` for a team line.
    private static func historyKeys(of lines: [SessionLinkHistoryLine]) -> [String] {
        lines.map { $0.message?.id ?? historyHeaderKey }
    }

    /// What the live file must keep of each team on top of its window, because its history may
    /// not hold it yet: entries not handed over or not written, and an ended team's last line.
    /// Nil while the history read at launch runs: the file then drops nothing. Empty without a
    /// history folder. Per team, only the entries since the last hand-over and those then on
    /// their way are looked at.
    private func unarchivedEntries(of candidate: [SessionLink]) -> [UUID: Set<String>]? {
        guard historyQueue != nil else { return [:] }
        guard historyReady else { return nil }
        var kept = unarchived.mapValues { Set($0.keys) }.merging(historyRetries) { $0.union($1) }
        for link in candidate {
            let mark = historyMarks[link.id]
            let start = mark.map { $0.count <= link.log.count ? $0.count : 0 } ?? 0
            // The new entries, and those on their way at the last hand-over: an entry that settled
            // after it is written only by the hand-over after this save.
            for index in (mark?.waiting ?? []) + Array(start..<link.log.count) where index < link.log.count {
                kept[link.id, default: []].insert(link.log[index].id)
            }
            if link.state == .ended, mark?.header != SessionLinkHistoryLine.header(of: link) {
                kept[link.id, default: []].insert(Self.historyHeaderKey)
            }
        }
        return kept
    }

    /// Answers once the history read at launch is in ``history`` and everything given to it
    /// since is on disk: for tests, and for whatever must read the files.
    public func historySaved() async {
        guard let historyQueue else { return }
        await historyLoading?.value
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            _ = historyQueue.yield(.flush(done))
        }
    }

    /// Says that teams changed: their revision moves on, and what their logs gained, or what of
    /// them settled since, goes to their history files off the main thread. Only the new and
    /// the waiting entries are looked at, never the whole log.
    private func noteChange(_ ids: [UUID]) {
        // What a write could not take goes again first, as the model holds it.
        var lines: [UUID: [SessionLinkHistoryLine]] = [:]
        if historyQueue != nil {
            for (team, keys) in historyRetries {
                guard let link = link(team) else { continue }
                if keys.contains(Self.historyHeaderKey) { lines[team, default: []].append(SessionLinkHistoryLine(team: SessionLinkHistoryLine.header(of: link))) }
                lines[team, default: []] += link.log.filter { keys.contains($0.id) && !$0.isUnresolved }.map { SessionLinkHistoryLine(message: $0) }
            }
            historyRetries = [:]
        }
        for id in ids {
            revisions[id, default: 0] += 1
            guard historyQueue != nil, let link = link(id) else { continue }
            var mark = historyMarks[id] ?? HistoryMark(count: 0, waiting: [], header: nil)
            // A log only grows while the app runs: one that shrank is looked at again whole.
            if link.log.count < mark.count {
                mark.count = 0
                mark.waiting = []
            }
            var teamLines: [SessionLinkHistoryLine] = []
            let header = SessionLinkHistoryLine.header(of: link)
            if header != mark.header {
                teamLines.append(SessionLinkHistoryLine(team: header))
                mark.header = header
            }
            var waiting: [Int] = []
            for index in mark.waiting + Array(mark.count..<link.log.count) where index < link.log.count {
                let message = link.log[index]
                if message.isUnresolved {
                    waiting.append(index)
                } else {
                    teamLines.append(SessionLinkHistoryLine(message: message))
                }
            }
            mark.count = link.log.count
            mark.waiting = waiting
            historyMarks[id] = mark
            if !teamLines.isEmpty { lines[id, default: []] += teamLines }
        }
        for (team, teamLines) in lines {
            for key in Self.historyKeys(of: teamLines) { unarchived[team, default: [:]][key, default: 0] += 1 }
        }
        if let historyQueue, !lines.isEmpty { historyQueue.yield(.append(lines)) }
    }

    /// The number that changes at each change of a team or of its history; 0 for one never seen.
    /// Not observed: views that read the team itself redraw when it changes.
    public func revision(of teamID: UUID) -> Int {
        revisions[teamID, default: 0]
    }

    /// A team's conversations with all their posts: the live log, and the history before it;
    /// for a team gone from ``links``, its history alone. Built once per revision of the team.
    public func chat(of teamID: UUID) -> SessionLinkChat {
        let revision = revisions[teamID, default: 0]
        if let cached = chats[teamID], cached.revision == revision { return cached.chat }
        let interval = signposter.beginInterval("links.chat", id: signposter.makeSignpostID())
        defer { signposter.endInterval("links.chat", interval) }
        let chat: SessionLinkChat
        if let live = link(teamID) {
            chat = SessionLinkChat(link: live, earlier: history[teamID]?.log ?? [])
        } else if let past = history[teamID] {
            chat = SessionLinkChat(link: past)
        } else {
            chat = SessionLinkChat()
        }
        chats[teamID] = (revision, chat)
        return chat
    }

    /// The teams of earlier launches that ended or are gone from the live file, from their
    /// history, read-only: each reads as ended.
    public var pastTeams: [SessionLink] {
        let live = Set(links.map(\.id))
        return history.values.filter { !live.contains($0.id) }.map { team in
            var team = team
            team.state = .ended
            return team
        }
    }

    /// A team by its id: a live one, else one from its history, as ended.
    public func team(_ id: UUID) -> SessionLink? {
        if let live = link(id) { return live }
        guard var past = history[id] else { return nil }
        past.state = .ended
        return past
    }

    // MARK: Read marks, saved off the main thread

    /// Records that the person read a conversation through `date`, its latest post: in memory
    /// at once, in the file a moment later, off the main thread. A lost read mark costs an
    /// unread badge, never a message, so the save does not come first here. Nothing happens
    /// when the mark is there already, nor for a team gone from ``links``.
    public func markRead(_ conversation: SessionLinkConversation, in linkID: UUID, through date: Date) {
        guard let index = links.firstIndex(where: { $0.id == linkID }),
              links[index].ownerRead[conversation.id].map({ $0 < date }) ?? true else { return }
        links[index].markRead(conversation, at: date)
        revisions[linkID, default: 0] += 1
        saveInBackground()
    }

    /// Writes the links to a file beside the live one off the main thread, then puts it in the
    /// live one's place on the main thread, unless a newer save got there first. One runs at a
    /// time; asked meanwhile, another follows with what memory holds then. A save that must do
    /// something first (keep a copy of an earlier layout, write down the older file's record)
    /// or may not run at all is the plain one's.
    private func saveInBackground() {
        guard let file else { return }
        guard fileProtection == nil, olderLayoutOnDisk == nil, olderFileRecordToKeep == nil else {
            persist()
            return
        }
        guard !backgroundSaveRunning else {
            backgroundSaveAgain = true
            return
        }
        backgroundSaveRunning = true
        backgroundSaveInterval = signposter.beginInterval("links.save.background", id: signposter.makeSignpostID())
        saveGeneration += 1
        let generation = saveGeneration
        let snapshot = links
        let unarchived = unarchivedEntries(of: snapshot)
        let temporary = file.url.deletingLastPathComponent().appendingPathComponent("." + file.url.lastPathComponent + ".saving")
        Task.detached(priority: .utility) { [weak self] in
            let failure: String?
            do {
                try SessionLinkFile(url: temporary).save(TraceLinksModel.stored(snapshot, unarchived: unarchived))
                failure = nil
            } catch {
                failure = error.localizedDescription
            }
            await self?.finishBackgroundSave(generation, from: temporary, failure: failure)
        }
    }

    /// Puts a save made off the main thread in place, or drops it when a newer one is on disk.
    private func finishBackgroundSave(_ generation: Int, from temporary: URL, failure: String?) {
        backgroundSaveRunning = false
        if let backgroundSaveInterval { signposter.endInterval("links.save.background", backgroundSaveInterval) }
        backgroundSaveInterval = nil
        if let failure {
            storageError = failure
            try? FileManager.default.removeItem(at: temporary)
        } else if generation > writtenGeneration, let file, rename(temporary.path, file.url.path) == 0 {
            writtenGeneration = generation
            if storageError != nil { storageError = nil }
        } else {
            try? FileManager.default.removeItem(at: temporary)
        }
        if backgroundSaveAgain {
            backgroundSaveAgain = false
            saveInBackground()
        }
        guard !backgroundSaveRunning else { return }
        let waiters = backgroundSaveWaiters
        backgroundSaveWaiters = []
        for waiter in waiters { waiter.resume() }
    }

    /// Answers once no save of read marks runs off the main thread any more: for tests, and
    /// for whatever must read the file.
    public func readMarksSaved() async {
        guard backgroundSaveRunning else { return }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            backgroundSaveWaiters.append(done)
        }
    }

    /// How the notice that the team rules were replaced starts.
    nonisolated static let rulesReplacedPrefix = "From cmux: The team rules were replaced."

    /// Tells each member of the teams that have not ended, once, that the team rules were
    /// replaced: the app installed role text that differs from what they read when they started.
    /// Saved at once; typed like any notice, so a paused team's members get it when it resumes.
    public func noteRoleTextChanged() {
        let before = links
        queueRoleReplacement()
        guard links != before else { return }
        persist()
        noteChange(links.indices.filter { links[$0] != before[$0] }.map { links[$0].id })
    }

    /// The newest team that ended, in this run or an earlier one (its history), of a workspace,
    /// or of any for nil; nil for none. It keeps a hub where no team runs, so its chats stay in reach.
    public func newestEndedTeam(inWorkspace workspaceID: UUID?) -> SessionLink? {
        let ended = links.filter { $0.state == .ended } + pastTeams
        return ended.filter { workspaceID == nil || $0.workspaceID == workspaceID }.max { $0.createdAt < $1.createdAt }
    }

    /// Restores teams without replaying messages or changing saved pause causes.
    static func restored(_ saved: [SessionLink]) -> [SessionLink] {
        saved.map { link in
            var link = link
            link.retireNoticesOfAnEarlierBuild()
            for index in link.log.indices where link.state != .ended {
                let message = link.log[index]
                if message.kind == .notice, message.typedText == nil,
                   message.text.hasPrefix(rulesReplacedPrefix),
                   message.state == .cancelled(reason: SessionLink.retiredNoticeReason),
                   let member = link.currentMember(inPanel: message.to), member.parking == nil {
                    link.log[index].state = .queued
                }
            }
            return link
        }
    }

    private func prompt(workspaceName: String = "") -> SessionLinkPrompt {
        SessionLinkPrompt(workspaceName: workspaceName, teamFoldersRoot: teamFoldersRoot?.path)
    }

    /// Queues one replacement for each existing member, then the layout upgrade saves it once.
    /// A member that has one waiting already gets no second.
    private func queueRoleReplacement() {
        let prompt = prompt()
        for index in links.indices where links[index].state != .ended {
            let team = links[index]
            for member in team.currentMembers where !team.log.contains(where: {
                $0.kind == .notice && $0.to == member.panelID && $0.isUnresolved && $0.text.hasPrefix(Self.rulesReplacedPrefix)
            }) {
                links[index].log.append(SessionLinkMessage(id: links[index].uniqueID(from: makeMessageID), kind: .notice, from: nil, to: member.panelID,
                    text: prompt.replacement(for: member, in: team), createdAt: now()))
            }
        }
    }

    /// What is written of a link. A post, which is every message of one send, is kept or
    /// dropped whole, so who it was for never depends on what is stored; each text of the app
    /// is a post of its own. Kept whatever their age: a post with a delivery still open or of
    /// unknown fate, a post for the person they have not read yet, the current CEO's latest
    /// report, and the person's latest message to each member, since a member's right to
    /// write to the person without going through the CEO is read from it. Of the settled
    /// posts, the newest ``storedLogLimit``. The order stays.
    ///
    /// It runs at every save, over a log that only grows while the app runs: the log is read
    /// twice, once for what stays whatever its age, once to drop the rest. Pure, so a save off
    /// the main thread runs it there.
    /// - Parameter unarchived: Entries the team's history may not hold yet, kept whatever their
    ///   age like an open delivery; nil keeps the whole log (the history read at launch runs).
    nonisolated static func stored(_ link: SessionLink, keeping unarchived: Set<String>? = []) -> SessionLink {
        guard let unarchived else { return link }
        var link = link
        let log = link.log
        // What stays whatever its age. An attempt nobody knows the fate of counts with the open
        // deliveries, so newer posts never push it out.
        var open: Set<String> = []
        var forOwner: [SessionLinkMessage] = []
        var latestFromOwner: [UUID: String] = [:]
        for message in log {
            if message.isUnresolved || unarchived.contains(message.id) { open.insert(message.postID) }
            if message.isForOwner { forOwner.append(message) }
            if message.isFromOwner { latestFromOwner[message.to] = message.postID }
        }

        // The newest settled posts, read from the end. A send's messages follow each other in
        // the log, so a change of name is a new post; everything from `windowStart` on stays.
        var newest: Set<String> = []
        var windowStart = log.endIndex
        var previous: String?
        while windowStart > log.startIndex {
            let postID = log[windowStart - 1].postID
            if postID != previous {
                if newest.count == storedLogLimit { break }
                if !open.contains(postID) { newest.insert(postID) }
                previous = postID
            }
            windowStart -= 1
        }

        // Before that, only what must stay. `newest` is looked at too: a post is kept whole
        // even in a log where its messages do not follow each other.
        var kept = open.union(newest)
        kept.formUnion(link.unreadPosts(among: forOwner).map(\.id))
        kept.formUnion(latestFromOwner.values)
        link.log = log[..<windowStart].filter { kept.contains($0.postID) } + log[windowStart...]
        return link
    }

    /// The links as the live file holds them, each by ``stored(_:keeping:)``: the teams that
    /// have not ended, and an ended one while its history may lack part of it.
    nonisolated static func stored(_ links: [SessionLink], unarchived: [UUID: Set<String>]?) -> [SessionLink] {
        links.compactMap { link in
            let kept = unarchived.map { $0[link.id] ?? [] }
            guard link.state != .ended || kept?.isEmpty != true else { return nil }
            return stored(link, keeping: kept)
        }
    }

    /// Writes the links as they are in memory.
    /// - Returns: False when the write failed.
    @discardableResult
    private func persist() -> Bool {
        save(links)
    }

    /// Writes those of `candidate` that have not ended. A failure is kept in ``storageError``
    /// for the person to see, and tells the caller, which must not go on as if the state were
    /// safe. A model without a file has nothing to write and always succeeds.
    /// - Returns: False when the write failed.
    private func save(_ candidate: [SessionLink]) -> Bool {
        guard let file else { return true }
        if let fileProtection {
            storageError = fileProtection
            return false
        }
        let interval = signposter.beginInterval("links.save", id: signposter.makeSignpostID())
        defer { signposter.endInterval("links.save", interval) }
        do {
            if let version = olderLayoutOnDisk {
                // An earlier build's file is replaced only once a copy of it exists; until
                // then this save fails like any other, and the next one tries again.
                try file.keepOlderLayout(version, now: now())
                olderLayoutOnDisk = nil
            }
            try file.save(Self.stored(candidate, unarchived: unarchivedEntries(of: candidate)))
            // Newer than any save still running off the main thread, which then drops its own.
            saveGeneration += 1
            writtenGeneration = saveGeneration
            if storageError != nil { storageError = nil }
            keepOlderFileRecord()
            return true
        } catch {
            storageError = error.localizedDescription
            return false
        }
    }

    /// Makes `changed` the link at `index` once it is on disk, and only then. What a sender is
    /// told was accepted must outlive a restart, so here the save comes before memory: a link
    /// that could not be saved never showed the change, and nothing has to be taken back.
    /// - Returns: False when it could not be saved; the link is then exactly as it was.
    private func commit(_ changed: SessionLink, at index: Int) -> Bool {
        guard changed != links[index] else { return true }
        var candidate = links
        candidate[index] = changed
        guard save(candidate) else { return false }
        links[index] = changed
        noteChange([changed.id])
        return true
    }

    /// What the person reads while a file that could be neither read nor copied is protected.
    private static let uncopiedFileMessage = "The saved teams could not be read or copied aside. Nothing is saved, so no team is started and no message is typed, until that file is moved away and the app is reopened."
    /// What the person reads while a later build's file is protected.
    private static let laterVersionMessage = "The saved teams come from a later version of the app. This version does not read them and saves nothing over them, so it starts no team and types no message. Update the app, or move that file away and open the app again."

    /// Twelve lowercase hexadecimal characters. A link checks each new one against its own
    /// messages, so two messages of a link never share one however long it runs.
    nonisolated public static func randomMessageID() -> String {
        SessionLink.randomReference()
    }

    /// The links of a workspace that have not ended.
    public func activeLinks(inWorkspace workspaceID: UUID) -> [SessionLink] {
        links.filter { $0.workspaceID == workspaceID && $0.state != .ended }
    }

    /// The link a terminal takes part in now, nil when it is a member of none that has not
    /// ended. A terminal whose member left its team takes part in it no more.
    public func link(containing panelID: UUID) -> SessionLink? {
        links.last { $0.state != .ended && $0.currentMember(inPanel: panelID) != nil }
    }

    /// Where the link a terminal takes part in now stands in ``links``.
    /// - Throws: ``SessionLinkError/alreadyLeft(_:)`` for a terminal whose member left its
    ///   team, ``SessionLinkError/notLinked`` for one that was never in a team still running.
    private func linkIndex(containing panelID: UUID) throws(SessionLinkError) -> Int {
        if let index = links.lastIndex(where: { $0.state != .ended && $0.currentMember(inPanel: panelID) != nil }) { return index }
        throw whyInNoTeam(panelID)
    }

    /// What a terminal that takes part in no team is told: that its member left its team, by
    /// name, or that it is linked to nothing.
    private func whyInNoTeam(_ panelID: UUID) -> SessionLinkError {
        let former = links.last { $0.state != .ended && $0.member(inPanel: panelID) != nil }?.member(inPanel: panelID)
        return former.map { .alreadyLeft($0.name) } ?? .notLinked
    }

    /// The link with an id.
    public func link(_ id: UUID) -> SessionLink? {
        links.first { $0.id == id }
    }

    /// Starts a link and queues each member's introduction, once it is saved. A member already
    /// in another link leaves that one first, so a terminal belongs to one link at a time.
    /// Names are checked here too, whoever asks: the link window, or a call on the app's socket.
    /// - Throws: ``SessionLinkError/notSaved`` when the save failed: no link is started, and a
    ///   member that would have left another link is still in it.
    /// - Parameters:
    ///   - hirePermissions: What the team's hires may start with, at most: the person's
    ///     choice in the window that starts it.
    ///   - ceo: The member the person chose as CEO in that window, nil for none yet. Each
    ///     introduction then says what the CEO is for its reader, so one text is typed per
    ///     member and no notice of the seat is queued, in one save.
    ///   - cto: The member in the other seat, nil for none yet: a VAS starts with both, the app
    ///     having started their sessions itself. Its introduction says the seat, in the same save.
    ///   - leads: The members the person made leads in that window. Each is a lead from the
    ///     first save, and its introduction says so with how to hire: no notice of the level
    ///     follows. A member left out keeps the level it came with.
    ///   - introducedAtLaunch: The introductions given on the command lines of sessions the app
    ///     started for the team, by terminal, see ``introductionsForLaunch(workspaceName:members:brief:ceo:cto:)``:
    ///     each is recorded as submitted under its reference, and never typed.
    /// - Throws: Also ``SessionLinkError/unknownMember(name:members:)`` for a CEO, a CTO or a
    ///   lead that is none of the members, and for one member in both seats: no link is started.
    /// - Returns: The new link's id.
    @discardableResult
    public func create(
        workspaceID: UUID, workspaceName: String, members: [SessionLinkMember], brief: String,
        hirePermissions: SessionLinkHirePermissions = .withoutAsking, ceo: UUID? = nil, cto: UUID? = nil,
        introducedAtLaunch: [UUID: SessionLinkLaunchIntroduction] = [:], projectName: String? = nil
    ) throws(SessionLinkError) -> UUID {
        var names: Set<String> = []
        for member in members {
            if SessionLinkName.problem(in: member.name) != nil { throw .invalidName(member.name) }
            if !names.insert(member.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()).inserted { throw .duplicateName(member.name) }
        }
        let panels = Set(members.map(\.panelID))
        guard ceo.map(panels.contains) ?? true, cto.map(panels.contains) ?? true, cto == nil || cto != ceo else {
            throw .unknownMember(name: "", members: members.map(\.name))
        }
        // Built beside the links and saved before it replaces them, like every change a caller
        // is told was accepted: a link that cannot be saved never existed.
        var changed = links
        for index in changed.indices where changed[index].state != .ended && changed[index].currentMembers.contains(where: { panels.contains($0.panelID) }) {
            changed[index].end()
        }
        // Under the id its launch introductions were written for, so the folder they name is its own.
        let reserved = introducedAtLaunch.values.compactMap(\.linkID).first.flatMap { id in changed.contains { $0.id == id } ? nil : id }
        let id = reserved ?? UUID()
        var link = SessionLink(id: id, workspaceID: workspaceID, members: members, brief: brief, createdAt: now(), hirePermissions: hirePermissions)
        // Its project name: the one given, unique among the live teams, else one made from the
        // workspace's title (wave L, L3).
        let taken = changed.filter { $0.state != .ended }.compactMap(\.projectName)
        if let projectName {
            link.projectName = Self.normalizedProjectName(projectName, taken: taken)
        } else {
            link.projectName = SessionLinkProjectName.suggested(from: workspaceName, taken: taken)
        }
        // His names from its first save, before anything it says is checked.
        // In their seats before the introductions are written: they say it, and nothing follows.
        link.setCEO(ceo)
        link.setCTO(cto)
        let prompt = prompt(workspaceName: workspaceName)
        let snapshot = link
        link.introduce(now: now(), makeID: makeMessageID, introducedAtLaunch: introducedAtLaunch) {
            prompt.introduction(for: $0, in: snapshot, reference: $1)
        }
        // The brief follows as the person's first message to the CEO (N4).
        link.queueBriefForCEO(now: now(), makeID: makeMessageID)
        // Its folder first: a team whose folder cannot be made does not start (turn 73). What
        // was made for it here is taken back when the team then cannot be saved: no trace.
        let made = teamFoldersRoot.map { root in (root: root, rootExisted: FileManager.default.fileExists(atPath: root.path)) }
        let folder: URL? = if made != nil { try prepareTeamFolder(of: link.id, name: link.projectName) } else { nil }
        changed.append(link)
        guard save(changed) else {
            if let folder, let made {
                try? FileManager.default.removeItem(at: folder)
                if !made.rootExisted { try? FileManager.default.removeItem(at: made.root) }
            }
            throw .notSaved
        }
        links = changed
        noteChange(changed.map(\.id))
        return link.id
    }

    // MARK: Let go and bring back (wave L, L15)

    /// Applies a change to the team holding `panelID`, saved before it answers.
    private func changingTeam<Result>(of panelID: UUID, _ change: (inout SessionLink) throws(SessionLinkError) -> Result) throws(SessionLinkError) -> Result {
        let index = try linkIndex(containing: panelID)
        var changed = links[index]
        let result = try change(&changed)
        guard commit(changed, at: index) else { throw .notSaved }
        return result
    }

    /// See ``SessionLink/letGo(_:by:why:now:)``.
    public func letGo(_ panelID: UUID, by actor: SessionLinkActor, why: String?) throws(SessionLinkError) {
        let date = now()
        try changingTeam(of: panelID) { (link: inout SessionLink) throws(SessionLinkError) in try link.letGo(panelID, by: actor, why: why, now: date) }
    }

    /// See ``SessionLink/confirmLetGo(_:now:)``.
    @discardableResult
    public func confirmLetGo(_ panelID: UUID) throws(SessionLinkError) -> Bool {
        let date = now()
        return try changingTeam(of: panelID) { (link: inout SessionLink) throws(SessionLinkError) in link.confirmLetGo(panelID, now: date) }
    }

    /// See ``SessionLink/bringBack(_:by:now:)``.
    public func bringBack(_ panelID: UUID, by actor: SessionLinkActor) throws(SessionLinkError) {
        let date = now()
        try changingTeam(of: panelID) { (link: inout SessionLink) throws(SessionLinkError) in try link.bringBack(panelID, by: actor, now: date) }
    }

    /// See ``SessionLink/confirmBroughtBack(_:now:)``.
    @discardableResult
    public func confirmBroughtBack(_ panelID: UUID) throws(SessionLinkError) -> Bool {
        let date = now()
        return try changingTeam(of: panelID) { (link: inout SessionLink) throws(SessionLinkError) in link.confirmBroughtBack(panelID, now: date) }
    }

    /// See ``SessionLink/parkingFailed(_:during:reason:now:)``.
    @discardableResult
    public func parkingFailed(_ panelID: UUID, during: SessionLinkParking.Operation, reason: String) throws(SessionLinkError) -> Bool {
        let date = now()
        return try changingTeam(of: panelID) { (link: inout SessionLink) throws(SessionLinkError) in link.parkingFailed(panelID, during: during, reason: reason, now: date) }
    }

    /// See ``SessionLink/setRights(_:of:)``: saved before it answers.
    @discardableResult
    public func setRights(_ rights: SessionLinkRights?, of panelID: UUID) throws(SessionLinkError) -> Bool {
        try changingTeam(of: panelID) { (link: inout SessionLink) throws(SessionLinkError) in link.setRights(rights, of: panelID) }
    }

    /// See ``SessionLink/moveMember(_:to:resuming:)``: saved before it answers; what the app saw of the
    /// old pane is dropped.
    public func moveMember(_ panelID: UUID, to newPanel: UUID, resuming: SessionID? = nil) throws(SessionLinkError) {
        try changingTeam(of: panelID) { (link: inout SessionLink) throws(SessionLinkError) in
            try link.moveMember(panelID, to: newPanel, resuming: resuming)
            if resuming != nil {
                _ = link.setRights(link.hirePermissions.rights, of: newPanel)
                _ = link.confirmBroughtBack(newPanel, now: now())
            }
        }
        waits[panelID] = nil
    }

    // MARK: Project names (wave L, L3)

    /// A project name as given, normalized and made unique among `taken`: never a refusal
    /// (target design 1, item 36). A name that holds nothing usable becomes "Team".
    private static func normalizedProjectName(_ name: String, taken: [String]) -> String {
        SessionLinkProjectName.suggested(from: name, taken: taken)
    }

    /// The project names of the live (not ended) teams, the given one left out.
    public func projectNames(besides linkID: UUID?) -> [String] {
        links.filter { $0.state != .ended && $0.id != linkID }.compactMap(\.projectName)
    }

    /// Sets or changes a team's project name, normalized and made unique, saved before it answers.
    /// Its own name again changes nothing.
    /// - Returns: The name it took.
    /// - Throws: ``SessionLinkError/notLinked`` for a team it does not know, and
    ///   ``SessionLinkError/notSaved`` when the save failed.
    @discardableResult
    public func setProjectName(_ name: String, in linkID: UUID) throws(SessionLinkError) -> String {
        guard let index = links.firstIndex(where: { $0.id == linkID }) else { throw .notLinked }
        let valid = Self.normalizedProjectName(name, taken: projectNames(besides: linkID))
        guard links[index].projectName != valid else { return valid }
        var changed = links[index]
        changed.projectName = valid
        guard commit(changed, at: index) else { throw .notSaved }
        return valid
    }

    /// Gives a team an earlier build saved its project name, once, made from the workspace's
    /// title; a team that has one keeps it, whatever the workspace is called now.
    /// - Returns: The team's project name; nil for a team it does not know, or when the save failed.
    @discardableResult
    public func ensureProjectName(in linkID: UUID, workspaceName: String) -> String? {
        guard let index = links.firstIndex(where: { $0.id == linkID }) else { return nil }
        if let name = links[index].projectName { return name }
        var changed = links[index]
        changed.projectName = SessionLinkProjectName.suggested(from: workspaceName, taken: projectNames(besides: linkID))
        guard commit(changed, at: index) else { return nil }
        return changed.projectName
    }

    /// Queues a member's message once it is saved. A message the app cannot save is refused:
    /// its sender is never told that something went which a restart would lose.
    /// - Throws: ``SessionLinkError/notSaved`` when the save failed; the link is then as it was.
    /// - Returns: The queued messages.
    /// - Parameter sendID: Stable logical-send identity, saved atomically with the messages.
    public func send(from panelID: UUID, to name: String, text: String, sendID: String? = nil) throws(SessionLinkError) -> [SessionLinkMessage] {
        let index = try linkIndex(containing: panelID)
        var changed = links[index]
        if let sendID {
            let earlier = changed.log.filter { $0.from == panelID && $0.sendID == sendID }
            if !earlier.isEmpty { return earlier }
        }
        let messages = try changed.send(from: panelID, to: name, text: text, now: now(), makeID: makeMessageID, sendID: sendID)
        guard commit(changed, at: index) else { throw .notSaved }
        return messages
    }

    public func introductionsForLaunch(
        workspaceName: String, members: [SessionLinkMember], brief: String, ceo: UUID?, cto: UUID?, linkID: UUID? = nil
    ) -> [UUID: SessionLinkLaunchIntroduction] {
        var team = SessionLink(id: linkID ?? UUID(), workspaceID: UUID(), members: members, brief: brief, createdAt: now())
        team.setCEO(ceo)
        team.setCTO(cto)
        let prompt = prompt(workspaceName: workspaceName)
        return Dictionary(uniqueKeysWithValues: team.currentMembers.map { member in
            let reference = makeMessageID()
            return (member.panelID, SessionLinkLaunchIntroduction(reference: reference,
                text: prompt.introduction(for: member, in: team, reference: reference), linkID: team.id))
        })
    }

    // MARK: Hiring

    public func hireProblem(_ hire: SessionLinkHire, by hirer: UUID, installedModels: Set<String>) -> SessionLinkError? {
        guard let link = link(containing: hirer) else { return whyInNoTeam(hirer) }
        return link.hireProblem(hire, by: hirer, installedModels: installedModels, rule: hiringRule)
    }

    /// Accepts a hire and writes it down in its team, saved before it answers: nothing may be
    /// opened for a hire a restart would not find. Asked again under the same request id, the
    /// answer is that hire as it stands, and nothing is written.
    /// - Parameter requestID: The request's id, which its sender repeats when it retries; one
    ///   is made for a request that gives none.
    /// - Throws: What the team refuses, see ``SessionLink/scheduleHire(_:by:requestID:limit:installedModels:now:rule:)``;
    ///   ``SessionLinkError/notSaved`` when the save failed, the team is then as it was.
    @discardableResult
    public func scheduleHire(_ hire: SessionLinkHire, by hirer: UUID, requestID: String, installedModels: Set<String>) throws(SessionLinkError) -> SessionLinkPendingHire {
        let index = try linkIndex(containing: hirer)
        var changed = links[index]
        let given = requestID.trimmingCharacters(in: .whitespacesAndNewlines)
        let pending = try changed.scheduleHire(
            hire, by: hirer, requestID: given.isEmpty ? UUID().uuidString : given, installedModels: installedModels,
            now: now(), makeID: makeMessageID, rule: hiringRule
        )
        guard commit(changed, at: index) else { throw .notSaved }
        return pending
    }

    /// Records that the app starts a hire now. Like what a delivery records, it happened: it
    /// stays in memory even when it cannot be saved, and the failed save shows in
    /// ``storageError``.
    /// - Returns: Whether that hire is being started; false for a request under which no hire
    ///   waits in that team, or one that failed.
    @discardableResult
    public func beginHire(requestID: String, in linkID: UUID) -> Bool {
        var isStarting = false
        let date = now()
        update(linkID) { link in isStarting = (try? link.beginHire(requestID: requestID, now: date)) != nil }
        return isStarting
    }

    public func introductionForLaunch(requestID: String, in linkID: UUID, workspaceName: String = "") throws(SessionLinkError) -> SessionLinkLaunchIntroduction {
        guard let link = links.first(where: { $0.id == linkID }) else { throw .notLinked }
        let hire = link.pendingHire(requestID: requestID)?.hire
        let prompt = prompt(workspaceName: workspaceName)
        return try link.introductionForLaunch(requestID: requestID, now: now(), makeID: makeMessageID) {
            prompt.introduction(for: $0, in: link, reference: $1, task: hire?.task ?? "")
        }
    }

    /// Makes a hire a member of its team, with its introduction queued and the hire written in
    /// the team's history, all saved before it answers: only then is anything delivered to it.
    /// Its introduction carries its assignment and the person's working rules as they are now.
    /// - Parameters:
    ///   - sessionID: The session the app started for it, nil while it does not know it.
    ///   - workspaceName: The workspace's name, for its introduction; empty when unknown.
    ///   - introducedAtLaunch: The introduction its agent was given on its command line; it is
    ///     recorded as submitted and never typed. Nil for a hire introduced by typing.
    /// - Throws: What the team refuses, see ``SessionLink/completeHire(requestID:panelID:sessionID:now:makeID:introducedAtLaunch:introduction:)``;
    ///   ``SessionLinkError/notLinked`` for a team the model does not hold;
    ///   ``SessionLinkError/notSaved`` when the save failed: it is then no member, and the
    ///   hire is still being started.
    @discardableResult
    public func completeHire(
        requestID: String, panelID: UUID, sessionID: SessionID?, in linkID: UUID, workspaceName: String = "",
        introducedAtLaunch: SessionLinkLaunchIntroduction? = nil
    ) throws(SessionLinkError) -> SessionLinkMember {
        guard let index = links.firstIndex(where: { $0.id == linkID }) else { throw .notLinked }
        // A terminal belongs to one team at a time.
        if let other = link(containing: panelID), other.id != linkID { throw .mayNotHire(SessionLink.terminalTakenReason) }
        var changed = links[index]
        let snapshot = changed
        let hire = snapshot.pendingHire(requestID: requestID)?.hire
        let prompt = prompt(workspaceName: workspaceName)
        let member = try changed.completeHire(
            requestID: requestID, panelID: panelID, sessionID: sessionID, now: now(), makeID: makeMessageID, introducedAtLaunch: introducedAtLaunch
        ) {
            prompt.introduction(for: $0, in: snapshot, reference: $1, task: hire?.task ?? "")
        }
        guard commit(changed, at: index) else { throw .notSaved }
        return member
    }

    /// See ``SessionLink/hireMayStart(requestID:)``: what the app's release check asks before it
    /// opens a terminal for a hire. Nil when it may start.
    public func hireMayStart(requestID: String, in linkID: UUID) -> SessionLinkError? {
        guard let link = link(linkID) else { return .notLinked }
        return link.hireMayStart(requestID: requestID)
    }

    /// Records that a hire could not be started, and why. It happened, so it stays in memory
    /// even when it cannot be saved; the failed save shows in ``storageError``.
    /// - Returns: Whether a hire waited under that request in that team.
    @discardableResult
    public func failHire(requestID: String, reason: String, in linkID: UUID) -> Bool {
        var wasWaiting = false
        let date = now()
        update(linkID) { link in wasWaiting = link.failHire(requestID: requestID, reason: reason, now: date) != nil }
        return wasWaiting
    }

    /// Puts a failed hire away once it is saved: the person read it.
    /// - Returns: Whether it is gone; false when there was none, or when it could not be saved.
    @discardableResult
    public func forgetHire(requestID: String, in linkID: UUID) -> Bool {
        guard let index = links.firstIndex(where: { $0.id == linkID }) else { return false }
        var changed = links[index]
        return changed.forgetHire(requestID: requestID) && commit(changed, at: index)
    }

    /// Lets a member of a team go, saved before it answers; see
    /// ``SessionLink/dismiss(_:by:now:makeID:)`` for who may and what it does. Closing its
    /// terminal is the caller's, after this, and only for a hire.
    /// - Throws: What the team refuses; ``SessionLinkError/notLinked`` for a team the model
    ///   does not hold; ``SessionLinkError/notSaved`` when the save failed: it is then still
    ///   a member, and nothing was cancelled.
    /// - Returns: The member as it left.
    @discardableResult
    public func dismiss(_ panelID: UUID, by actor: SessionLinkActor, in linkID: UUID) throws(SessionLinkError) -> SessionLinkMember {
        guard let index = links.firstIndex(where: { $0.id == linkID }) else { throw .notLinked }
        var changed = links[index]
        let member = try changed.dismiss(panelID, by: actor, now: now(), makeID: makeMessageID)
        guard commit(changed, at: index) else { throw .notSaved }
        setWait(nil, forPanel: panelID)
        return member
    }

    /// Changes what the hires of a team may start with, at most, once it is saved: the
    /// person's choice on the Details page. Hires already started keep what they have; a
    /// worker waiting for the seats, or agreed to and not started, waits for them again and
    /// is told to them anew, see ``SessionLink/setHirePermissions(_:now:makeID:)``.
    /// - Returns: Whether the team now has that ceiling.
    @discardableResult
    public func setHirePermissions(_ permissions: SessionLinkHirePermissions, in linkID: UUID) -> Bool {
        guard let index = links.firstIndex(where: { $0.id == linkID }), links[index].state != .ended else { return false }
        var changed = links[index]
        changed.setHirePermissions(permissions)
        return commit(changed, at: index)
    }

    // MARK: Decisions on a report

    // MARK: Staffing and steps (wave M)

    /// Saves one branch's retirement before its host starts cleanup.
    @discardableResult
    public func endStep(branch: UUID? = nil, by panelID: UUID) throws(SessionLinkError) -> [UUID] {
        let date = now()
        return try changingTeam(of: panelID) { (link: inout SessionLink) throws(SessionLinkError) in try link.endStep(branch: branch, by: panelID, now: date, makeID: makeMessageID) }
    }

    /// Pauses a team's deliveries, recorded, once it is saved.
    /// - Returns: Whether the team is now paused and saved.
    @discardableResult
    public func pause(_ reason: SessionLink.PauseReason, in linkID: UUID) -> Bool {
        guard let index = links.firstIndex(where: { $0.id == linkID }), links[index].state == .active else { return false }
        var changed = links[index]
        changed.pause(reason, now: now())
        return commit(changed, at: index)
    }

    /// Resumes a team's deliveries, with one notice per member that the pause decided nothing,
    /// all in one save. See ``SessionLink/resume(now:makeID:)``.
    /// - Returns: Whether the team delivers again, saved; false for a team not paused, or when the save failed.
    @discardableResult
    public func resume(in linkID: UUID) -> Bool {
        guard let index = links.firstIndex(where: { $0.id == linkID }) else { return false }
        var changed = links[index]
        changed.resume(now: now())
        guard changed != links[index] else { return false }
        return commit(changed, at: index)
    }

    /// Queues what the person wrote in the hub for some members of a link, once it is saved.
    /// - Throws: ``SessionLinkError/notSaved`` when the save failed; the link is then as it was.
    /// - Returns: The queued messages, one per recipient.
    @discardableResult
    public func sendFromOwner(in linkID: UUID, to recipients: [UUID], text: String) throws(SessionLinkError) -> [SessionLinkMessage] {
        guard let index = links.firstIndex(where: { $0.id == linkID }) else { throw .notLinked }
        var changed = links[index]
        let messages = try changed.sendFromOwner(to: recipients, text: text, now: now(), makeID: makeMessageID)
        guard commit(changed, at: index) else { throw .notSaved }
        return messages
    }

    /// Saves the exact pending text before any terminal input is accepted.
    public func beginAttempt(_ messageID: String, in linkID: UUID, typedText: String? = nil) -> Bool {
        guard let index = links.firstIndex(where: { $0.id == linkID }) else { return false }
        // Nothing is typed before what became of the older file is written down. Without that
        // record the older file is read again if this build's file is ever lost, and it must
        // then find that nothing was typed since: so the record comes first, by a save.
        if olderFileRecordToKeep != nil { persist() }
        guard olderFileRecordToKeep == nil else { return false }
        var changed = links[index]
        guard changed.markAttempted(messageID, at: now(), typedText: typedText) else { return false }
        return commit(changed, at: index)
    }

    /// Records why a member waits, or with nil that it does not; unchanged values write nothing.
    public func setWait(_ wait: SessionLinkWait?, forPanel panelID: UUID) {
        guard waits[panelID] != wait else { return }
        waits[panelID] = wait
    }

    /// Changes one link. Memory is the truth here, saved or not: what the delivery records (a
    /// text typed, Enter pressed, a receipt) happened in a terminal and cannot be taken back,
    /// and a state rolled back would let a typed message be typed twice. A failed save shows
    /// in ``storageError`` and is made up by the next one that works.
    public func update(_ linkID: UUID, _ change: (inout SessionLink) -> Void) {
        guard let index = links.firstIndex(where: { $0.id == linkID }) else { return }
        let before = links[index]
        change(&links[index])
        guard links[index] != before else { return }
        persist()
        noteChange([linkID])
    }

    /// Links with a message ready to deliver.
    public var linksWithPendingDeliveries: [SessionLink] {
        links.filter { link in link.isActive && link.currentMembers.contains { link.nextDelivery(to: $0.panelID) != nil } }
    }
}
