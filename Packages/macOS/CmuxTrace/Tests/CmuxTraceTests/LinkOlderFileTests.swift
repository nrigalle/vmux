import Foundation
import Testing
@testable import CmuxTrace

/// The teams have a file of their own. The file earlier builds wrote is read once, to move its
/// teams in, and is never written, moved or renamed: a build that goes back to it finds it
/// exactly as it left it.
@MainActor
@Suite("The teams' own file")
struct LinkOlderFileTests {
    /// When the app is launched in these tests.
    private let launch = Date(timeIntervalSince1970: 1_900_000_000)

    /// The folder the app keeps its files in: the file earlier builds wrote, the path of this
    /// build's own file, and the path of the record of what became of the older one.
    private struct Store {
        let directory: TestDirectory
        let older: URL
        let own: URL
        let record: URL
        /// The older file's bytes as an earlier build left them; empty when there is none.
        let original: Data

        /// The names of the files in the folder.
        var files: [String] {
            get throws { try FileManager.default.contentsOfDirectory(atPath: directory.url.path).sorted() }
        }
    }

    /// A folder with an older file holding `fixture`, or none with nil, and no file of this
    /// build's own yet.
    private func makeStore(olderFile fixture: String?) throws -> Store {
        let directory = try TestDirectory()
        let older = directory.url.appendingPathComponent("links.json")
        let original = Data((fixture ?? "").utf8)
        if fixture != nil { try original.write(to: older) }
        return Store(
            directory: directory, older: older, own: directory.url.appendingPathComponent("teams.json"),
            record: directory.url.appendingPathComponent("teams.older-file.json"), original: original
        )
    }

    /// A launch of the app on a store. References of new notices come from a counter, so two
    /// launches on the same teams give the same ones.
    private func launchApp(on store: Store, at date: Date? = nil) -> TraceLinksModel {
        var next = 0
        return TraceLinksModel(fileURL: store.own, olderFileURL: store.older, now: { date ?? launch }, makeMessageID: {
            next += 1
            return String(format: "%012x", next)
        })
    }

    /// The version a teams file says it is written in.
    private func version(of url: URL) throws -> Int? {
        (try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])?["version"] as? Int
    }

    /// What the record of the older file says.
    private func record(of store: Store) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(contentsOf: store.record)) as? [String: Any])
    }

    /// Teams without the references a launch draws at random for messages that still wait: each
    /// reference is replaced by its message's place in the log, in the message, in its post and
    /// in its text. Two launches on the same file then compare equal.
    private func withoutRandomReferences(_ links: [SessionLink]) -> [SessionLink] {
        links.map { link in
            var link = link
            var places: [String: String] = [:]
            for (place, message) in link.log.enumerated() { places[message.id] = "#\(place)" }
            link.log = link.log.map { message in
                var copy = SessionLinkMessage(
                    id: places[message.id] ?? message.id, kind: message.kind, from: message.from, to: message.to,
                    text: message.text.replacingOccurrences(of: message.id, with: places[message.id] ?? message.id),
                    createdAt: message.createdAt, state: message.state,
                    postID: places[message.postID] ?? message.postID, audience: message.audience, event: message.event
                )
                copy.typedText = message.typedText
                return copy
            }
            return link
        }
    }

    private func members(_ names: String...) -> [SessionLinkMember] {
        names.map { SessionLinkMember(panelID: UUID(), sessionID: nil, provider: .claude, name: $0, role: "") }
    }

    // MARK: The move

    @Test func theTeamsOfAnOlderFileAreMovedInByTheRulesOfALoad() throws {
        let layouts = [
            ("version 1", LinkFileFixtures.versionOne, 3),
            ("version 2", LinkFileFixtures.versionTwo, 1),
            ("version 2 with hub fields", LinkFileFixtures.versionTwoWithHubFields, 2),
            ("version 3", LinkFileFixtures.versionThree, 1),
            ("version 4", LinkFileFixtures.versionFour, 1),
            ("version 5", LinkFileFixtures.versionFive, 1),
            ("version 6", LinkFileFixtures.versionSix, 1),
            ("version 7", LinkFileFixtures.versionSeven, 1),
        ]
        for (layout, fixture, teams) in layouts {
            let store = try makeStore(olderFile: fixture)
            let moved = launchApp(on: store)
            #expect(moved.storageError == nil, "\(layout)")
            #expect(moved.unreadableFile == nil, "\(layout)")
            #expect(moved.links.count == teams, "\(layout)")

            // The same teams as when that file is this build's own and is loaded in place:
            // nothing typed again, no CEO inferred, waiting messages renamed, notices queued.
            let inPlace = try makeStore(olderFile: fixture)
            var next = 0
            // The same team folders as the moved teams, so their texts name the same paths.
            let loaded = TraceLinksModel(fileURL: inPlace.older, now: { launch }, makeMessageID: {
                next += 1
                return String(format: "%012x", next)
            }, teamFoldersRoot: moved.teamFoldersRoot)
            #expect(withoutRandomReferences(moved.links) == withoutRandomReferences(loaded.links), "\(layout)")

            // They are in this build's file, in its layout, at once; and the older file is as
            // it was, with nothing put beside it but this build's file and the record.
            #expect(try version(of: store.own) == SessionLinkDocument.currentVersion,"\(layout)")
            #expect(try Data(contentsOf: store.older) == store.original, "\(layout)")
            #expect(try store.files == ["links.json", "teams.json", "teams.older-file.json"], "\(layout)")
            // The next launch reads this build's file and finds the same teams.
            #expect(launchApp(on: store, at: launch.addingTimeInterval(60)).links == moved.links, "\(layout)")
            #expect(try Data(contentsOf: store.older) == store.original, "\(layout)")
        }
    }

    @Test func theMoveIsWrittenDown() throws {
        let store = try makeStore(olderFile: LinkFileFixtures.versionOne)
        _ = launchApp(on: store)
        let record = try record(of: store)
        #expect(record["outcome"] as? String == "moved")
        #expect(record["olderFile"] as? String == "links.json")
        #expect(record["teams"] as? Int == 3)
        #expect(record["settledAt"] as? String == "2030-03-17T17:46:40Z")
    }

    // MARK: Once

    @Test func anOlderFileThatChangesLaterIsNotReadAgain() throws {
        let store = try makeStore(olderFile: LinkFileFixtures.versionOne)
        let first = launchApp(on: store)
        let teams = first.links.map(\.id)
        #expect(teams.count == 3)

        // An earlier build runs again and leaves other teams in its file.
        let changed = Data(LinkFileFixtures.versionTwo.utf8)
        try changed.write(to: store.older)
        let second = launchApp(on: store, at: launch.addingTimeInterval(60))
        #expect(second.links.map(\.id) == teams)
        #expect(try Data(contentsOf: store.older) == changed)

        // Then its file is damaged: were it read, the person would be told it cannot be read.
        let damaged = Data("{ not the teams".utf8)
        try damaged.write(to: store.older)
        let third = launchApp(on: store, at: launch.addingTimeInterval(120))
        #expect(third.links.map(\.id) == teams)
        #expect(third.unreadableFile == nil)
        #expect(third.storageError == nil)
        #expect(try Data(contentsOf: store.older) == damaged)
        #expect(try store.files == ["links.json", "teams.json", "teams.older-file.json"])
    }

    @Test func theOlderFileIsNotReadAgainWhenThisBuildsFileIsLost() throws {
        let store = try makeStore(olderFile: LinkFileFixtures.versionOne)
        let first = launchApp(on: store)
        let waiting = try #require(first.links.first?.log.first { $0.isPending })
        // A message that waited in the older file is typed by this build.
        first.update(first.links[0].id) { $0.markSent(waiting.id, at: launch) }

        // This build's file is lost. Reading the older file again would put that message back
        // in line and type it a second time: the record says its teams were moved already.
        try FileManager.default.removeItem(at: store.own)
        let second = launchApp(on: store, at: launch.addingTimeInterval(60))
        #expect(second.links.isEmpty)
        #expect(second.unreadableFile == nil)
        #expect(second.storageError == nil)
        #expect(try store.files == ["links.json", "teams.older-file.json"])

        // Teams can be started; they are saved in this build's file, and the older one stays.
        let teamID = try second.create(workspaceID: UUID(), workspaceName: "w", members: members("A", "B"), brief: "")
        #expect(launchApp(on: store, at: launch.addingTimeInterval(120)).links.map(\.id) == [teamID])
        #expect(try Data(contentsOf: store.older) == store.original)
        #expect(try record(of: store)["outcome"] as? String == "moved")
    }

    @Test func aLostRecordIsWrittenAgainAndTheOlderFileStillNotRead() throws {
        let store = try makeStore(olderFile: LinkFileFixtures.versionOne)
        let teams = launchApp(on: store).links.map(\.id)
        try FileManager.default.removeItem(at: store.record)
        try Data(LinkFileFixtures.versionTwo.utf8).write(to: store.older)

        // This build's file is there: that alone says the older one is not to be read.
        let second = launchApp(on: store, at: launch.addingTimeInterval(60))
        #expect(second.links.map(\.id) == teams)
        // The record is back at once, saying it does not know what was taken then.
        let record = try record(of: store)
        #expect(record["outcome"] as? String == "unrecorded")
        #expect(record["teams"] as? Int == 0)
    }

    // MARK: A first save that fails

    @Test func aFirstSaveThatFailsLeavesNoFileOfThisBuildAndTheOlderFileAsItWas() throws {
        let store = try makeStore(olderFile: LinkFileFixtures.versionOne)
        // The folder takes no new file: the older one can be read, nothing can be saved.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: store.directory.url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.directory.url.path) }
        let model = launchApp(on: store)
        // The teams show, and the person is told they are not saved. Nothing half-made is
        // left, no record says they were moved, and nothing is typed or accepted meanwhile.
        #expect(model.links.count == 3)
        #expect(model.storageError != nil)
        #expect(try store.files == ["links.json"])
        #expect(try Data(contentsOf: store.older) == store.original)
        let lead = try #require(model.links.first?.members.first)
        #expect(throws: SessionLinkError.notSaved) { try model.setProjectName("Renamed", in: model.links[0].id) }
        let waiting = try #require(model.links.first?.log.first { $0.isPending })
        #expect(!model.beginAttempt(waiting.id, in: model.links[0].id))

        // A launch while saving still fails starts over from the older file.
        let again = launchApp(on: store, at: launch.addingTimeInterval(60))
        #expect(again.links.map(\.id) == model.links.map(\.id))
        #expect(try store.files == ["links.json"])

        // Saving works again: the next change makes this build's file, whole, and the record.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.directory.url.path)
        try again.setProjectName("Renamed", in: again.links[0].id)
        #expect(again.storageError == nil)
        #expect(try version(of: store.own) == SessionLinkDocument.currentVersion)
        #expect(try store.files == ["links.json", "teams.json", "teams.older-file.json"])
        #expect(try record(of: store)["outcome"] as? String == "moved")
        #expect(try record(of: store)["teams"] as? Int == 3)
        #expect(try Data(contentsOf: store.older) == store.original)
        #expect(launchApp(on: store, at: launch.addingTimeInterval(120)).links == again.links)
    }

    // MARK: Nothing typed before the move is written down

    @Test func nothingIsTypedBeforeWhatBecameOfTheOlderFileIsWrittenDown() throws {
        let store = try makeStore(olderFile: LinkFileFixtures.versionOne)
        // Something sits where the record goes: this build's file can be written, the record not.
        try FileManager.default.createDirectory(at: store.record, withIntermediateDirectories: false)
        let model = launchApp(on: store)
        #expect(model.links.count == 3)
        #expect(try version(of: store.own) == SessionLinkDocument.currentVersion)
        // The person is told. Until the record is there nothing is typed: were this build's
        // file lost now, the older one would be read again, and must find nothing typed since.
        #expect(model.storageError != nil)
        let team = try #require(model.links.first)
        let waiting = try #require(team.log.first { $0.isPending })
        #expect(!model.beginAttempt(waiting.id, in: team.id))
        #expect(model.link(team.id)?.log.first { $0.id == waiting.id }?.isPending == true)
        // What members send is still accepted and saved; it waits like the rest.
        let sent = try model.setProjectName("Renamed", in: model.links[0].id)
        #expect(sent == "Renamed")
        #expect(!model.beginAttempt(waiting.id, in: team.id))

        // The way is clear again: the next attempt writes the record first, then goes on.
        try FileManager.default.removeItem(at: store.record)
        #expect(model.beginAttempt(waiting.id, in: team.id))
        #expect(model.storageError == nil)
        #expect(try record(of: store)["outcome"] as? String == "moved")
        #expect(try record(of: store)["teams"] as? Int == 3)
        #expect(try Data(contentsOf: store.older) == store.original)
    }

    // MARK: An older file that cannot be read

    @Test func anOlderFileThatCannotBeReadIsToldAndBlocksNothing() throws {
        let store = try makeStore(olderFile: String(LinkFileFixtures.versionOne.prefix(300)))
        let model = launchApp(on: store)
        // The person can learn of it for the whole run. Saving is not in question, and the
        // file is left alone: no copy beside it, nothing written.
        #expect(model.links.isEmpty)
        #expect(model.unreadableFile == TraceLinksModel.UnreadableFile(name: "links.json", isOlderFile: true, laterVersion: nil, copyName: nil))
        #expect(model.storageError == nil)
        #expect(try store.files == ["links.json"])

        // Teams are started and saved in this build's file.
        let teamID = try model.create(workspaceID: UUID(), workspaceName: "w", members: members("A", "B"), brief: "")
        #expect(model.storageError == nil)
        #expect(model.unreadableFile?.isOlderFile == true)
        // Its team folder too, in the app's own folder (N3).
        #expect(try store.files == ["links.json", "team-folders", "teams.json", "teams.older-file.json"])
        #expect(try record(of: store)["outcome"] as? String == "unreadable")
        #expect(try Data(contentsOf: store.older) == store.original)

        // From then on the older file is not read, even once it reads well again: its teams
        // would join what this build has done since.
        try Data(LinkFileFixtures.versionOne.utf8).write(to: store.older)
        let second = launchApp(on: store, at: launch.addingTimeInterval(60))
        #expect(second.links.map(\.id) == [teamID])
        #expect(second.unreadableFile == nil)
    }

    @Test func anOlderFileThatReadsAgainBeforeThisBuildSavedAnythingIsMovedIn() throws {
        let store = try makeStore(olderFile: "{ not the teams")
        #expect(launchApp(on: store).links.isEmpty)
        #expect(try store.files == ["links.json"])
        // Nothing of this build exists yet, so nothing was settled: the next launch looks again.
        try Data(LinkFileFixtures.versionOne.utf8).write(to: store.older)
        let second = launchApp(on: store, at: launch.addingTimeInterval(60))
        #expect(second.links.count == 3)
        #expect(second.unreadableFile == nil)
        #expect(try record(of: store)["outcome"] as? String == "moved")
    }

    @Test func anOlderFileOfALaterLayoutIsToldAndLeftAlone() throws {
        let store = try makeStore(olderFile: LinkFileFixtures.versionSixteen.replacingOccurrences(of: "\"version\" : 16", with: "\"version\" : 17"))
        let model = launchApp(on: store)
        #expect(model.links.isEmpty)
        #expect(model.unreadableFile == TraceLinksModel.UnreadableFile(name: "links.json", isOlderFile: true, laterVersion: 17, copyName: nil))
        #expect(model.storageError == nil)
        // It is not this build's file: nothing is ever saved over it anyway, so teams start.
        _ = try model.create(workspaceID: UUID(), workspaceName: "w", members: members("A", "B"), brief: "")
        #expect(try Data(contentsOf: store.older) == store.original)
        #expect(try version(of: store.own) == SessionLinkDocument.currentVersion)
    }

    // MARK: No older file, or none to consider

    @Test func withoutAnOlderFileNothingIsWrittenUntilATeamIsStarted() throws {
        let store = try makeStore(olderFile: nil)
        let model = launchApp(on: store)
        #expect(model.links.isEmpty)
        #expect(model.unreadableFile == nil)
        #expect(try store.files.isEmpty)
        let teamID = try model.create(workspaceID: UUID(), workspaceName: "w", members: members("A", "B"), brief: "")
        #expect(try store.files == ["team-folders", "teams.json", "teams.older-file.json"])
        #expect(try record(of: store)["outcome"] as? String == "absent")

        // An earlier build that runs after that leaves a file: it is its own, never read here.
        try Data(LinkFileFixtures.versionOne.utf8).write(to: store.older)
        #expect(launchApp(on: store, at: launch.addingTimeInterval(60)).links.map(\.id) == [teamID])
    }

    @Test func anEmptyOlderFileIsSettledToo() throws {
        let store = try makeStore(olderFile: "[]")
        #expect(launchApp(on: store).links.isEmpty)
        // This build's file exists from now on, holding no team, so the older one is not read later.
        #expect(try version(of: store.own) == SessionLinkDocument.currentVersion)
        #expect(try record(of: store)["teams"] as? Int == 0)
        try Data(LinkFileFixtures.versionOne.utf8).write(to: store.older)
        #expect(launchApp(on: store, at: launch.addingTimeInterval(60)).links.isEmpty)
    }

    @Test func theSameFileGivenTwiceOrNoFileOfItsOwnConsidersNoOlderFile() throws {
        // The same file as both: it is this build's own, loaded and saved in place as before.
        let store = try makeStore(olderFile: LinkFileFixtures.versionOne)
        let inPlace = TraceLinksModel(fileURL: store.older, olderFileURL: store.older, now: { launch })
        #expect(inPlace.links.count == 3)
        #expect(try version(of: store.older) == SessionLinkDocument.currentVersion)
        #expect(try store.files == ["links.json", "links.v1-1900000000.json"])

        // No file of its own: nothing is read and nothing is written.
        let other = try makeStore(olderFile: LinkFileFixtures.versionOne)
        let inMemory = TraceLinksModel(olderFileURL: other.older, now: { launch })
        #expect(inMemory.links.isEmpty)
        #expect(try other.files == ["links.json"])
        #expect(try Data(contentsOf: other.older) == other.original)
    }
    @Test func aFileOfThisBuildThatIsThereAlreadyKeepsTheOlderOneUnread() throws {
        // This build's file in an older layout of its own, as a later change of layout leaves
        // it: it is brought up to date in place, with a copy kept beside it as before.
        let store = try makeStore(olderFile: LinkFileFixtures.versionOne)
        let own = Data(LinkFileFixtures.versionTwo.utf8)
        try own.write(to: store.own)
        let model = launchApp(on: store)
        #expect(model.links.count == 1)
        // Nothing of that file had to change at the launch, so it is still as it was; what
        // became of the older file is written down all the same.
        #expect(try Data(contentsOf: store.own) != own)
        #expect(try record(of: store)["outcome"] as? String == "unrecorded")
        // Its first save writes this build's layout, with a copy of the earlier one beside it.
        let team = try #require(model.links.first)
        let member = try #require(team.members.first)
        model.update(team.id) { $0.members[0].role = member.role + " saved" }
        #expect(model.storageError == nil)
        #expect(try version(of: store.own) == SessionLinkDocument.currentVersion)
        #expect(try Data(contentsOf: store.directory.url.appendingPathComponent("teams.v2-1900000000.json")) == own)
        #expect(try Data(contentsOf: store.older) == store.original)
        #expect(try record(of: store)["outcome"] as? String == "unrecorded")
    }

}
