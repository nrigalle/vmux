import Foundation
import Testing
@testable import CmuxTrace

/// Plan point 6: every message of every team is kept for good, in a history file per team
/// written off the main thread, also once the team ended; the posts of the live file migrate
/// in; read marks are saved off the main thread and only when something newer was read.
@MainActor
@Suite("Team history")
struct LinkHistoryTests {
    private let ceo = UUID()
    private let cto = UUID()

    private var members: [SessionLinkMember] {
        [
            SessionLinkMember(panelID: ceo, sessionID: nil, provider: .codex, name: "Chief", role: ""),
            SessionLinkMember(panelID: cto, sessionID: nil, provider: .claude, name: "Tech", role: ""),
        ]
    }

    /// The person's line with the CEO.
    private var ceoLine: SessionLinkConversation {
        SessionLinkConversation(agents: [ceo])
    }

    /// A clock that moves one second at each reading, so every message has its own time.
    private final class Clock {
        var date = Date(timeIntervalSince1970: 1_900_000_000)
        func tick() -> Date {
            date = date.addingTimeInterval(1)
            return date
        }
    }

    private struct Files {
        let links: URL
        let history: URL
    }

    private func files(in directory: TestDirectory) -> Files {
        Files(links: directory.url.appendingPathComponent("teams.json"), history: directory.url.appendingPathComponent("teams.history", isDirectory: true))
    }

    /// A model over the files, as a launch of the app makes it.
    private func launch(_ files: Files, clock: Clock, history: Bool = true) -> TraceLinksModel {
        TraceLinksModel(fileURL: files.links, now: { clock.tick() }, historyFolder: history ? files.history : nil)
    }

    @Test func everyPostOutlivesTheLiveWindowAndARelaunch() async throws {
        let directory = try TestDirectory()
        let files = files(in: directory)
        let clock = Clock()
        let first = launch(files, clock: clock)
        await first.historySaved()
        let teamID = try first.create(workspaceID: UUID(), workspaceName: "w", members: members, brief: "", ceo: ceo)
        let count = TraceLinksModel.storedLogLimit + 60
        for index in 0..<count { _ = try first.send(from: ceo, to: "@owner", text: "Report \(index)") }
        // Read once the history holds every post (until then the live file keeps them all),
        // so the live file keeps only its window of the newest posts.
        await first.historySaved()
        let last = try #require(first.chat(of: teamID).posts(of: ceoLine).last)
        first.markRead(ceoLine, in: teamID, through: last.createdAt)
        await first.readMarksSaved()

        let second = launch(files, clock: clock)
        await second.historySaved()
        let live = try #require(second.link(teamID))
        #expect(live.log.filter { $0.kind == .message }.count == TraceLinksModel.storedLogLimit)
        // Nothing older is lost: the history holds it, and the chat shows it once each.
        #expect(second.history[teamID]?.log.filter { $0.kind == .message }.count == count)
        let posts = second.chat(of: teamID).posts(of: ceoLine)
        #expect(posts.map(\.text) == (0..<count).map { "Report \($0)" })
        #expect(Set(posts.map(\.id)).count == count)
    }

    @Test func anEndedTeamIsKeptAndReadsAsEnded() async throws {
        let directory = try TestDirectory()
        let files = files(in: directory)
        let clock = Clock()
        let first = launch(files, clock: clock)
        let workspaceID = UUID()
        let teamID = try first.create(workspaceID: workspaceID, workspaceName: "w", members: members, brief: "", ceo: ceo)
        _ = try first.send(from: ceo, to: "@owner", text: "Done: the export ships.")
        first.update(teamID) { $0.end() }
        await first.historySaved()

        let second = launch(files, clock: clock)
        await second.historySaved()
        // The live file no longer holds it; its history does.
        #expect(second.link(teamID) == nil)
        #expect(second.pastTeams.map(\.id) == [teamID])
        #expect(second.team(teamID)?.state == .ended)
        #expect(second.team(teamID)?.members.map(\.name) == ["Chief", "Tech"])
        #expect(second.chat(of: teamID).posts(of: ceoLine).map(\.text) == ["Done: the export ships."])
        // It keeps its workspace's hub, so its chats stay in reach.
        #expect(second.newestEndedTeam(inWorkspace: workspaceID)?.id == teamID)
        #expect(second.newestEndedTeam(inWorkspace: UUID()) == nil)
    }

    @Test func theLiveFileAndTheCopiesOfEarlierLayoutsMigrateIn() async throws {
        let directory = try TestDirectory()
        let files = files(in: directory)
        let clock = Clock()
        // A build without history: a team only a copy of an earlier layout still holds, and
        // one of the live file.
        let older = TraceLinksModel(fileURL: directory.url.appendingPathComponent("source.json"), now: { clock.tick() })
        let goneID = try older.create(workspaceID: UUID(), workspaceName: "w", members: members, brief: "", ceo: ceo)
        _ = try older.send(from: ceo, to: "@owner", text: "From a team the live file lost.")
        try FileManager.default.copyItem(at: directory.url.appendingPathComponent("source.json"), to: directory.url.appendingPathComponent("teams.v15-1900000000.json"))
        let withoutHistory = launch(files, clock: clock, history: false)
        let liveID = try withoutHistory.create(workspaceID: UUID(), workspaceName: "w", members: members.map { member in
            var member = member
            member.panelID = UUID()
            return member
        }, brief: "")
        #expect(!FileManager.default.fileExists(atPath: files.history.path))

        // The first launch with history moves both in.
        let migrated = launch(files, clock: clock)
        await migrated.historySaved()
        #expect(Set(migrated.history.keys) == [goneID, liveID])
        #expect(migrated.pastTeams.map(\.id) == [goneID])
        #expect(migrated.chat(of: goneID).posts(of: ceoLine).map(\.text) == ["From a team the live file lost."])
        #expect(FileManager.default.fileExists(atPath: files.history.appendingPathComponent(goneID.uuidString + ".jsonl").path))

        // A later launch writes nothing twice.
        let size = try FileManager.default.attributesOfItem(atPath: files.history.appendingPathComponent(goneID.uuidString + ".jsonl").path)[.size] as? Int
        let again = launch(files, clock: clock)
        await again.historySaved()
        #expect(try FileManager.default.attributesOfItem(atPath: files.history.appendingPathComponent(goneID.uuidString + ".jsonl").path)[.size] as? Int == size)
    }

    /// The first launch with history migrates a live file holding more posts than the live
    /// window (unread reports stay in it whatever their age), and keeps every one of them in the
    /// history it answers, not only the newest ``TraceLinksModel/storedLogLimit``.
    @Test func aMigrationOfMoreThanTheLiveWindowKeepsEveryPost() async throws {
        let directory = try TestDirectory()
        let files = files(in: directory)
        let clock = Clock()
        let withoutHistory = launch(files, clock: clock, history: false)
        let teamID = try withoutHistory.create(workspaceID: UUID(), workspaceName: "w", members: members, brief: "", ceo: ceo)
        let count = TraceLinksModel.storedLogLimit + 60
        for index in 0..<count { _ = try withoutHistory.send(from: ceo, to: "@owner", text: "Report \(index)") }
        #expect(!FileManager.default.fileExists(atPath: files.history.path))

        let migrated = launch(files, clock: clock)
        await migrated.historySaved()
        // The live file held them all, unread, so this is the migration of more than 200 posts.
        #expect(migrated.link(teamID)?.log.filter { $0.kind == .message }.count == count)
        let kept = try #require(migrated.history[teamID]).log.filter { $0.kind == .message }
        #expect(kept.map(\.text) == (0..<count).map { "Report \($0)" })
        // And its file, read again as a later launch reads it, holds them all too.
        let store = SessionLinkHistoryStore(folder: files.history, linksFile: files.links)
        #expect(await store.read(store.file(of: teamID))?.log.filter { $0.kind == .message }.count == count)
    }

    @Test func aMessageIsWrittenOnceItSettlesNotWhileItWaits() async throws {
        let directory = try TestDirectory()
        let files = files(in: directory)
        let clock = Clock()
        let model = launch(files, clock: clock)
        let teamID = try model.create(workspaceID: UUID(), workspaceName: "w", members: members, brief: "", ceo: ceo)
        let queued = try model.sendFromOwner(in: teamID, to: [cto], text: "Start with the export.")
        await model.historySaved()
        let store = SessionLinkHistoryStore(folder: files.history, linksFile: nil)
        #expect(await store.read(store.file(of: teamID))?.log.contains { $0.id == queued[0].id } == false)

        let sentAt = clock.tick()
        model.update(teamID) { $0.markSent(queued[0].id, at: sentAt) }
        await model.historySaved()
        let written = await store.read(store.file(of: teamID))?.log.first { $0.id == queued[0].id }
        #expect(written?.state == .sent(at: sentAt))
    }

    @Test func aReadMarkIsSavedOffTheMainThreadAndOnlyWhenSomethingNewerWasRead() async throws {
        let directory = try TestDirectory()
        let files = files(in: directory)
        let clock = Clock()
        let model = launch(files, clock: clock, history: false)
        let teamID = try model.create(workspaceID: UUID(), workspaceName: "w", members: members, brief: "", ceo: ceo)
        _ = try model.send(from: ceo, to: "@owner", text: "Ready.")
        let date = try #require(model.chat(of: teamID).posts(of: ceoLine).last?.createdAt)

        model.markRead(ceoLine, in: teamID, through: date)
        #expect(model.link(teamID)?.ownerRead[ceoLine.id] == date)
        // Memory has it at once; the file only once the save off the main thread is in place,
        // which this test, holding the main thread, has not let happen yet.
        #expect(TraceLinksModel(fileURL: files.links).link(teamID)?.ownerRead[ceoLine.id] == nil)
        await model.readMarksSaved()
        #expect(TraceLinksModel(fileURL: files.links).link(teamID)?.ownerRead[ceoLine.id] == date)

        // Read again through the same post: nothing changes, nothing is saved.
        let revision = model.revision(of: teamID)
        model.markRead(ceoLine, in: teamID, through: date)
        #expect(model.revision(of: teamID) == revision)
    }

    @Test func aChatTakesTheHistoryBeforeTheLogOnceEachInTimeOrder() {
        var team = SessionLink(workspaceID: UUID(), members: members, brief: "", createdAt: Date(timeIntervalSince1970: 0))
        team.setCEO(ceo)
        func report(_ id: String, _ seconds: TimeInterval, _ text: String) -> SessionLinkMessage {
            SessionLinkMessage(
                id: id, kind: .message, from: ceo, to: SessionLink.ownerID, text: text, createdAt: Date(timeIntervalSince1970: seconds),
                state: .sent(at: Date(timeIntervalSince1970: seconds)), audience: [SessionLink.ownerID]
            )
        }
        team.log = [report("c", 30, "third"), report("d", 40, "fourth")]
        let earlier = [report("b", 20, "second"), report("a", 10, "first"), report("c", 30, "third, as the file had it")]
        let chat = SessionLinkChat(link: team, earlier: earlier)
        #expect(chat.posts(of: ceoLine).map(\.text) == ["first", "second", "third", "fourth"])
    }

    // MARK: Durable history

    /// A history file the app cannot write to, as a full disk or a locked file leaves it.
    private func lockHistory(of teamID: UUID, in files: Files, _ locked: Bool) throws {
        let file = files.history.appendingPathComponent(teamID.uuidString + ".jsonl")
        try FileManager.default.setAttributes([.posixPermissions: locked ? 0o444 : 0o644], ofItemAtPath: file.path)
    }

    /// Posts whose history write failed stay in the live file, whatever their age, until a
    /// write works: a relaunch then finds every one of them.
    @Test func aPostWhoseHistoryWriteFailedOutlivesTheLiveWindow() async throws {
        let directory = try TestDirectory()
        let files = files(in: directory)
        let clock = Clock()
        let first = launch(files, clock: clock)
        let teamID = try first.create(workspaceID: UUID(), workspaceName: "w", members: members, brief: "", ceo: ceo)
        _ = try first.send(from: ceo, to: "@owner", text: "Report 0")
        await first.historySaved()
        try lockHistory(of: teamID, in: files, true)
        let count = TraceLinksModel.storedLogLimit + 20
        for index in 1...count { _ = try first.send(from: ceo, to: "@owner", text: "Report \(index)") }
        let last = try #require(first.chat(of: teamID).posts(of: ceoLine).last)
        first.markRead(ceoLine, in: teamID, through: last.createdAt)
        await first.readMarksSaved()
        await first.historySaved()
        #expect(first.historyError != nil)
        try lockHistory(of: teamID, in: files, false)

        let second = launch(files, clock: clock)
        await second.historySaved()
        #expect(second.history[teamID]?.log.filter { $0.kind == .message }.count == count + 1)
        #expect(second.chat(of: teamID).posts(of: ceoLine).map(\.text) == (0...count).map { "Report \($0)" })
    }

    /// An old message that settles while the history cannot be written stays in the live file
    /// from the very save that settles it: a quit right then loses nothing.
    @Test func anOldMessageThatSettlesUnwrittenStaysInTheLiveFile() async throws {
        let directory = try TestDirectory()
        let files = files(in: directory)
        let clock = Clock()
        let first = launch(files, clock: clock)
        await first.historySaved()
        let teamID = try first.create(workspaceID: UUID(), workspaceName: "w", members: members, brief: "", ceo: ceo)
        // The person's message to Tech waits for delivery; a later one is their latest to it,
        // which the live file keeps by its own rule, so this one is kept only while on its way.
        let waiting = try first.sendFromOwner(in: teamID, to: [cto], text: "Start with the export.")
        _ = try first.sendFromOwner(in: teamID, to: [cto], text: "Then the import.")
        for index in 0..<(TraceLinksModel.storedLogLimit + 10) { _ = try first.send(from: ceo, to: "@owner", text: "Report \(index)") }
        await first.historySaved()
        let last = try #require(first.chat(of: teamID).posts(of: ceoLine).last)
        first.markRead(ceoLine, in: teamID, through: last.createdAt)
        await first.readMarksSaved()
        try lockHistory(of: teamID, in: files, true)
        let sentAt = clock.tick()
        first.update(teamID) { $0.markSent(waiting[0].id, at: sentAt) }
        await first.historySaved()
        try lockHistory(of: teamID, in: files, false)

        let second = launch(files, clock: clock)
        await second.historySaved()
        #expect(second.history[teamID]?.log.first { $0.id == waiting[0].id }?.state == .sent(at: sentAt))
    }

    /// A failed write is tried again with the next change, in the same run.
    @Test func aFailedHistoryWriteIsTriedAgainWithTheNextChange() async throws {
        let directory = try TestDirectory()
        let files = files(in: directory)
        let clock = Clock()
        let model = launch(files, clock: clock)
        let teamID = try model.create(workspaceID: UUID(), workspaceName: "w", members: members, brief: "", ceo: ceo)
        _ = try model.send(from: ceo, to: "@owner", text: "Written.")
        await model.historySaved()
        try lockHistory(of: teamID, in: files, true)
        _ = try model.send(from: ceo, to: "@owner", text: "Not written yet.")
        await model.historySaved()
        try lockHistory(of: teamID, in: files, false)
        _ = try model.send(from: ceo, to: "@owner", text: "Written with the one before.")
        await model.historySaved()
        #expect(model.historyError == nil)
        let store = SessionLinkHistoryStore(folder: files.history, linksFile: nil)
        #expect(await store.read(store.file(of: teamID))?.log.map(\.text) == ["Written.", "Not written yet.", "Written with the one before."])
    }

    /// An ended team leaves the live file only once its history holds its last posts: a quit
    /// or a failed write in between loses nothing.
    @Test func anEndedTeamStaysInTheLiveFileUntilItsHistoryHasItAll() async throws {
        let directory = try TestDirectory()
        let files = files(in: directory)
        let clock = Clock()
        let first = launch(files, clock: clock)
        let teamID = try first.create(workspaceID: UUID(), workspaceName: "w", members: members, brief: "", ceo: ceo)
        _ = try first.send(from: ceo, to: "@owner", text: "Started.")
        await first.historySaved()
        try lockHistory(of: teamID, in: files, true)
        _ = try first.send(from: ceo, to: "@owner", text: "Done: the export ships.")
        first.update(teamID) { $0.end() }
        await first.historySaved()
        try lockHistory(of: teamID, in: files, false)

        let second = launch(files, clock: clock)
        await second.historySaved()
        #expect(second.team(teamID)?.state == .ended)
        #expect(second.chat(of: teamID).posts(of: ceoLine).map(\.text) == ["Started.", "Done: the export ships."])
        // Once its history has it all, the next save drops it from the live file.
        _ = try second.create(workspaceID: UUID(), workspaceName: "w", members: members.map { member in
            var member = member
            member.panelID = UUID()
            return member
        }, brief: "")
        #expect(TraceLinksModel(fileURL: files.links).links.contains { $0.id == teamID } == false)
    }

    /// A line a crash cut short is left alone: the next record starts on a line of its own, so
    /// it is read back.
    @Test func aRecordAppendedAfterACutLineIsKept() async throws {
        let directory = try TestDirectory()
        let files = files(in: directory)
        let teamID = UUID()
        var team = SessionLink(id: teamID, workspaceID: UUID(), members: members, brief: "", createdAt: Date(timeIntervalSince1970: 0))
        team.setCEO(ceo)
        let store = SessionLinkHistoryStore(folder: files.history, linksFile: nil)
        _ = await store.perform(.append([teamID: [SessionLinkHistoryLine(team: SessionLinkHistoryLine.header(of: team))]]))
        let file = await store.file(of: teamID)
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"message":{"id":"cut"#.utf8))
        try handle.close()
        let report = SessionLinkMessage(
            id: "000000000001", kind: .message, from: ceo, to: SessionLink.ownerID, text: "After the crash.",
            createdAt: Date(timeIntervalSince1970: 10), state: .sent(at: Date(timeIntervalSince1970: 10)), audience: [SessionLink.ownerID]
        )
        _ = await store.perform(.append([teamID: [SessionLinkHistoryLine(message: report)]]))
        #expect(await store.read(file)?.log.map(\.text) == ["After the crash."])
    }

    /// A member brought back in a new pane keeps one conversation: what its history holds under
    /// its old pane, older than the live window, follows it.
    @Test func aMovedMemberKeepsItsWholeConversationAfterARelaunch() async throws {
        let directory = try TestDirectory()
        let files = files(in: directory)
        let clock = Clock()
        let session = SessionID(provider: .codex, nativeID: "ceo-conversation")
        var seats = members
        seats[0].sessionID = session
        let first = launch(files, clock: clock)
        let teamID = try first.create(workspaceID: UUID(), workspaceName: "w", members: seats, brief: "", ceo: ceo)
        let count = TraceLinksModel.storedLogLimit + 30
        for index in 0..<count { _ = try first.send(from: ceo, to: "@owner", text: "Report \(index)") }
        // Every post written and read: the live file keeps only its window, the oldest posts
        // are in the history alone, under the CEO's first pane.
        await first.historySaved()
        let last = try #require(first.chat(of: teamID).posts(of: ceoLine).last)
        first.markRead(ceoLine, in: teamID, through: last.createdAt)
        await first.readMarksSaved()
        let newPane = UUID()
        try first.moveMember(ceo, to: newPane, resuming: session)
        await first.historySaved()
        let moved = SessionLinkConversation(agents: [newPane])
        #expect(first.chat(of: teamID).posts(of: moved).count == count)
        // What the person read stays read in the conversation's new name.
        #expect(first.link(teamID)?.unreadForOwner == 0)
        first.markRead(moved, in: teamID, through: last.createdAt)
        await first.readMarksSaved()

        let second = launch(files, clock: clock)
        await second.historySaved()
        #expect(second.chat(of: teamID).posts(of: moved).map(\.text) == (0..<count).map { "Report \($0)" })
        #expect(second.chat(of: teamID).posts(of: ceoLine).isEmpty)
    }

    // MARK: Writes on their way

    /// The team line of a team, as its history writes it.
    private func teamLine(of model: TraceLinksModel, _ teamID: UUID) throws -> SessionLinkHistoryLine {
        SessionLinkHistoryLine(team: SessionLinkHistoryLine.header(of: try #require(model.link(teamID))))
    }

    /// Two team lines on their way, a new name then the end: the first one written does not let
    /// the ended team leave the live file while its last line waits. The writes are acknowledged
    /// by hand, since the test holds the main actor and the store's own answers wait.
    @Test func anOlderTeamLineWrittenKeepsAnEndedTeamWhoseLastLineWaits() async throws {
        let directory = try TestDirectory()
        let files = files(in: directory)
        let clock = Clock()
        let model = launch(files, clock: clock)
        await model.historySaved()
        let teamID = try model.create(workspaceID: UUID(), workspaceName: "w", members: members, brief: "", ceo: ceo)
        _ = try model.send(from: ceo, to: "@owner", text: "Started.")
        // Nothing left on its way (the introductions typed), so the end changes the team line only.
        model.update(teamID) { team in
            for entry in team.log where entry.isUnresolved { team.markSent(entry.id, at: clock.tick()) }
        }
        await model.historySaved()
        _ = try model.setProjectName("Exports", in: teamID)
        let renamed = try teamLine(of: model, teamID)
        model.update(teamID) { $0.end() }
        model.noteHistoryWrite(SessionLinkHistoryStore.Outcome(written: [teamID: [renamed]]))
        #expect(TraceLinksModel(fileURL: files.links).links.contains { $0.id == teamID })
    }

    /// An older team line that failed is never written after a newer one that worked: what goes
    /// again is the team as the model holds it.
    @Test func aRetriedTeamLineNeverOverwritesANewerOne() async throws {
        let directory = try TestDirectory()
        let files = files(in: directory)
        let clock = Clock()
        let model = launch(files, clock: clock)
        await model.historySaved()
        let teamID = try model.create(workspaceID: UUID(), workspaceName: "w", members: members, brief: "", ceo: ceo)
        await model.historySaved()
        _ = try model.setProjectName("Older", in: teamID)
        let older = try teamLine(of: model, teamID)
        _ = try model.setProjectName("Newer", in: teamID)
        let newer = try teamLine(of: model, teamID)
        model.noteHistoryWrite(SessionLinkHistoryStore.Outcome(failed: [teamID: [older]], failure: "The disk is full."))
        model.noteHistoryWrite(SessionLinkHistoryStore.Outcome(written: [teamID: [newer]]))
        _ = try model.send(from: ceo, to: "@owner", text: "Later.")
        await model.historySaved()
        let store = SessionLinkHistoryStore(folder: files.history, linksFile: nil)
        #expect(await store.read(store.file(of: teamID))?.projectName == "Newer")
    }

    /// What the launch could not write is noted before the history counts as read: an ended team
    /// whose last lines are still unwritten stays in the live file.
    @Test func aFailedWriteAtLaunchKeepsAnEndedTeamInTheLiveFile() async throws {
        let directory = try TestDirectory()
        let files = files(in: directory)
        let clock = Clock()
        let first = launch(files, clock: clock)
        await first.historySaved()
        let teamID = try first.create(workspaceID: UUID(), workspaceName: "w", members: members, brief: "", ceo: ceo)
        _ = try first.send(from: ceo, to: "@owner", text: "Started.")
        await first.historySaved()
        try lockHistory(of: teamID, in: files, true)
        defer { try? lockHistory(of: teamID, in: files, false) }
        _ = try first.send(from: ceo, to: "@owner", text: "Done: the export ships.")
        first.update(teamID) { $0.end() }
        await first.historySaved()

        let second = launch(files, clock: clock)
        await second.historySaved()
        #expect(TraceLinksModel(fileURL: files.links).links.contains { $0.id == teamID })
    }

    /// A first import from the copies of earlier layouts that could not write one team is done
    /// again at the next launch, until it is complete.
    @Test func aFirstImportCutShortIsDoneAgainAtTheNextLaunch() async throws {
        let directory = try TestDirectory()
        let files = files(in: directory)
        let clock = Clock()
        let older = TraceLinksModel(fileURL: directory.url.appendingPathComponent("source.json"), now: { clock.tick() })
        let goneID = try older.create(workspaceID: UUID(), workspaceName: "w", members: members, brief: "", ceo: ceo)
        _ = try older.send(from: ceo, to: "@owner", text: "From a team the live file lost.")
        try FileManager.default.copyItem(at: directory.url.appendingPathComponent("source.json"), to: directory.url.appendingPathComponent("teams.v15-1900000000.json"))
        _ = launch(files, clock: clock, history: false)
        // The first import's write of that team failed: its file's place is taken.
        let blocker = files.history.appendingPathComponent(goneID.uuidString + ".jsonl", isDirectory: true)
        try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: true)
        let first = launch(files, clock: clock)
        await first.historySaved()
        try FileManager.default.removeItem(at: blocker)

        let second = launch(files, clock: clock)
        await second.historySaved()
        #expect(second.pastTeams.map(\.id) == [goneID])
        #expect(second.chat(of: goneID).posts(of: ceoLine).map(\.text) == ["From a team the live file lost."])
    }

    /// Copies of earlier layouts are taken in the order they were made, not by their names
    /// (".v14-" sorts before ".v8-"): a past team keeps its newest state.
    @Test func earlierLayoutCopiesAreTakenOldestFirst() async throws {
        let directory = try TestDirectory()
        let files = files(in: directory)
        let clock = Clock()
        let source = directory.url.appendingPathComponent("source.json")
        let older = TraceLinksModel(fileURL: source, now: { clock.tick() })
        let goneID = try older.create(workspaceID: UUID(), workspaceName: "w", members: members, brief: "", ceo: ceo)
        _ = try older.setProjectName("Before", in: goneID)
        try FileManager.default.copyItem(at: source, to: directory.url.appendingPathComponent("teams.v8-1900000000.json"))
        _ = try older.setProjectName("After", in: goneID)
        try FileManager.default.copyItem(at: source, to: directory.url.appendingPathComponent("teams.v14-1900000100.json"))
        _ = launch(files, clock: clock, history: false)

        let migrated = launch(files, clock: clock)
        await migrated.historySaved()
        #expect(migrated.team(goneID)?.projectName == "After")
    }

    // MARK: Launch order and repeated imports

    /// A change made to a team while the history read at launch runs is written after the
    /// launch's own lines: the history ends with the team as the model holds it.
    @Test func aChangeMadeWhileTheLaunchRunsIsWrittenAfterIt() async throws {
        let directory = try TestDirectory()
        let files = files(in: directory)
        let clock = Clock()
        let first = launch(files, clock: clock)
        await first.historySaved()
        let teamID = try first.create(workspaceID: UUID(), workspaceName: "w", members: members, brief: "", ceo: ceo)
        _ = try first.send(from: ceo, to: "@owner", text: "Started.")
        await first.historySaved()

        let second = launch(files, clock: clock)
        let renamed = try second.setProjectName("Renamed", in: teamID)
        await second.historySaved()
        let store = SessionLinkHistoryStore(folder: files.history, linksFile: nil)
        #expect(await store.read(store.file(of: teamID))?.projectName == renamed)
        #expect(renamed == "Renamed")
    }

    /// An import done again after one cut short adds only what the history lacks: a team it
    /// already holds, changed and ended after the first import, keeps its newer state.
    @Test func aRetriedImportKeepsWhatTheHistoryHoldsNewer() async throws {
        let directory = try TestDirectory()
        let files = files(in: directory)
        let clock = Clock()
        let source = directory.url.appendingPathComponent("source.json")
        let older = TraceLinksModel(fileURL: source, now: { clock.tick() })
        let keptID = try older.create(workspaceID: UUID(), workspaceName: "w", members: members, brief: "", ceo: ceo)
        _ = try older.setProjectName("Old", in: keptID)
        let otherCEO = UUID()
        let others = [SessionLinkMember(panelID: otherCEO, sessionID: nil, provider: .claude, name: "Boss", role: ""),
                      SessionLinkMember(panelID: UUID(), sessionID: nil, provider: .codex, name: "Hand", role: "")]
        let goneID = try older.create(workspaceID: UUID(), workspaceName: "w", members: others, brief: "", ceo: otherCEO)
        _ = try older.send(from: otherCEO, to: "@owner", text: "From the team that ended.")
        try FileManager.default.copyItem(at: source, to: directory.url.appendingPathComponent("teams.v15-1900000000.json"))
        _ = try older.setProjectName("New", in: keptID)
        older.update(goneID) { $0.end() }
        try FileManager.default.copyItem(at: source, to: files.links)
        // The first import cannot write the team that ended: its file's place is taken.
        let blocker = files.history.appendingPathComponent(goneID.uuidString + ".jsonl", isDirectory: true)
        try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: true)
        let first = launch(files, clock: clock)
        await first.historySaved()
        _ = try first.setProjectName("Newest", in: keptID)
        first.update(keptID) { $0.end() }
        await first.historySaved()
        try FileManager.default.removeItem(at: blocker)

        let second = launch(files, clock: clock)
        await second.historySaved()
        #expect(second.team(keptID)?.projectName == "Newest")
        #expect(second.chat(of: goneID).posts(of: SessionLinkConversation(agents: [otherCEO])).map(\.text) == ["From the team that ended."])
    }

    /// The launch's answer never lowers the count of a write on its way: an ended team whose last
    /// team line still waits stays in the live file when the launch reports it wrote a team line
    /// of that team too. Driven by hand, since the test holds the main actor.
    @Test func theLaunchAnswerKeepsAnEndedTeamWhoseLastLineWaits() async throws {
        let directory = try TestDirectory()
        let files = files(in: directory)
        let clock = Clock()
        let model = launch(files, clock: clock)
        await model.historySaved()
        let teamID = try model.create(workspaceID: UUID(), workspaceName: "w", members: members, brief: "", ceo: ceo)
        model.update(teamID) { team in
            for entry in team.log where entry.isUnresolved { team.markSent(entry.id, at: clock.tick()) }
        }
        await model.historySaved()
        model.update(teamID) { $0.end() }
        let launchLine = try teamLine(of: model, teamID)
        model.historyLoaded(model.history, outcome: SessionLinkHistoryStore.Outcome(written: [teamID: [launchLine]]))
        #expect(TraceLinksModel(fileURL: files.links).links.contains { $0.id == teamID })
    }
}
