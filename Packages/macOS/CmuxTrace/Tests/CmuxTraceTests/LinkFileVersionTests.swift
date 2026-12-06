import Foundation
import Testing
@testable import CmuxTrace

/// The links file across builds: every layout an earlier build wrote loads with its meaning,
/// every save writes this build's layout, and a file from a later build is left alone.
@MainActor
@Suite("Links file versions")
struct LinkFileVersionTests {
    /// When the app is launched in these tests: it dates the copies set aside.
    private let launch = Date(timeIntervalSince1970: 1_900_000_000)

    /// The identifier a fixture gives a link or a member: its layout's prefix and a short tail.
    private func id(_ prefix: String, _ tail: String) -> UUID {
        UUID(uuidString: "\(prefix)000000-0000-4000-8000-\(String(repeating: "0", count: 12 - tail.count))\(tail)")!
    }

    /// A date as the fixtures write it: seconds since 2001.
    private func date(_ seconds: Double) -> Date {
        Date(timeIntervalSinceReferenceDate: seconds)
    }

    /// Writes a fixture as the links file of a folder.
    private func file(_ fixture: String, in directory: TestDirectory) throws -> URL {
        let url = directory.url.appendingPathComponent("links.json")
        try Data(fixture.utf8).write(to: url)
        return url
    }

    /// What a links file holds, as JSON values: two files compare by their keys and values,
    /// whatever their spacing.
    private func json(_ data: Data) throws -> NSDictionary {
        try #require(JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    /// The version a links file says it is written in.
    private func version(of url: URL) throws -> Int? {
        try json(Data(contentsOf: url))["version"] as? Int
    }

    /// The names of the files in a folder.
    private func files(in directory: TestDirectory) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.url.path).sorted()
    }

    // MARK: Version 1

    // MARK: Version 2

    // MARK: Version 3

    // MARK: Version 4

    // MARK: Version 5

    // MARK: Version 6

    // MARK: Version 7

    // MARK: Version 8

    // MARK: Version 9

    // MARK: A later version

    @Test func aFileFromALaterVersionIsNotDecodedAndNeverReplaced() throws {
        let directory = try TestDirectory()
        let fixture = Data(LinkFileFixtures.versionSixteen.replacingOccurrences(of: "\"version\" : 16", with: "\"version\" : 17").utf8)
        let url = try file(LinkFileFixtures.versionSixteen.replacingOccurrences(of: "\"version\" : 16", with: "\"version\" : 17"), in: directory)
        let model = TraceLinksModel(fileURL: url, now: { launch })
        // Its number alone stops it: read as this build's layout its team would decode, and
        // lose on the next save what this build has no name for.
        #expect(model.links.isEmpty)
        let asThisBuilds = LinkFileFixtures.versionSixteen.replacingOccurrences(of: "\"version\" : 16", with: "\"version\" : 15")
        #expect(try JSONDecoder().decode(SessionLinkDocument.self, from: Data(asThisBuilds.utf8)).links.count == 1)
        // It stays where it is, as it is. No copy is needed, and none is made at each launch.
        #expect(try Data(contentsOf: url) == fixture)
        #expect(try files(in: directory) == ["links.json"])
        // The person is told, in plain words, for the whole run.
        let told = "The saved teams come from a later version of the app. This version does not read them and saves nothing over them, so it starts no team and types no message. Update the app, or move that file away and open the app again."
        #expect(model.storageError == told)
        #expect(model.unreadableFile == TraceLinksModel.UnreadableFile(name: "links.json", isOlderFile: false, laterVersion: 17, copyName: nil))

        // Nothing is ever saved over it: a team that cannot be saved is not started.
        let members = [
            SessionLinkMember(panelID: UUID(), sessionID: nil, provider: .claude, name: "A", role: ""),
            SessionLinkMember(panelID: UUID(), sessionID: nil, provider: .codex, name: "B", role: ""),
        ]
        #expect(throws: SessionLinkError.notSaved) {
            try model.create(workspaceID: UUID(), workspaceName: "w", members: members, brief: "")
        }
        #expect(model.links.isEmpty)
        #expect(model.storageError == told)
        #expect(try Data(contentsOf: url) == fixture)
        #expect(try files(in: directory) == ["links.json"])

        // The next launch of this build finds it the same, and the later build reads its own file.
        let again = TraceLinksModel(fileURL: url, now: { launch.addingTimeInterval(3_600) })
        #expect(again.links.isEmpty)
        #expect(again.unreadableFile?.laterVersion == 17)
        #expect(try Data(contentsOf: url) == fixture)
        #expect(try files(in: directory) == ["links.json"])
    }

    @Test func aDamagedFileIsSetAsideAndSaidToBeUnreadable() throws {
        let directory = try TestDirectory()
        let damaged = String(LinkFileFixtures.versionFive.prefix(400))
        let url = try file(damaged, in: directory)
        let model = TraceLinksModel(fileURL: url, now: { launch })
        #expect(model.links.isEmpty)
        #expect(try Data(contentsOf: directory.url.appendingPathComponent("links.unreadable-1900000000.json")) == Data(damaged.utf8))
        // Not a later version: nothing says a newer app would read it.
        #expect(model.storageError == "The saved teams could not be read. They were kept as links.unreadable-1900000000.json.")
        #expect(model.unreadableFile == TraceLinksModel.UnreadableFile(name: "links.json", isOlderFile: false, laterVersion: nil, copyName: "links.unreadable-1900000000.json"))
    }

    @Test func aFileThatLoadsLeavesNothingToTellThePerson() throws {
        for fixture in [LinkFileFixtures.versionOne, LinkFileFixtures.versionTwo, LinkFileFixtures.versionTwoWithHubFields, LinkFileFixtures.versionThree, LinkFileFixtures.versionFour, LinkFileFixtures.versionFive, LinkFileFixtures.versionSix, LinkFileFixtures.versionSeven] {
            let directory = try TestDirectory()
            let model = TraceLinksModel(fileURL: try file(fixture, in: directory), now: { launch })
            #expect(!model.links.isEmpty)
            #expect(model.unreadableFile == nil)
            #expect(model.storageError == nil)
        }
        // No file at all is nothing to tell either.
        let directory = try TestDirectory()
        #expect(TraceLinksModel(fileURL: directory.url.appendingPathComponent("links.json")).unreadableFile == nil)
    }

    // MARK: Copies of older layouts

    @Test func anOlderFileIsNotWrittenOverBeforeACopyOfItExists() throws {
        let directory = try TestDirectory()
        let fixture = Data(LinkFileFixtures.versionTwo.utf8)
        let url = try file(LinkFileFixtures.versionTwo, in: directory)
        // Something already has the name the copy would take, so the copy cannot be made.
        let taken = directory.url.appendingPathComponent("links.v2-1900000000.json")
        try Data("not the links".utf8).write(to: taken)
        var clock = launch
        let model = TraceLinksModel(fileURL: url, now: { clock })
        let author = id("B2", "A1")

        // The links are read, but nothing replaces the file: the builds that wrote it cannot
        // read this build's layout, so their bytes must exist somewhere first.
        #expect(model.links.count == 1)
        #expect(try Data(contentsOf: url) == fixture)
        #expect(throws: SessionLinkError.notSaved) { try model.setProjectName("Renamed", in: model.links[0].id) }
        #expect(model.storageError != nil)
        #expect(try Data(contentsOf: url) == fixture)

        // A second later the copy gets a name of its own, and saving goes on.
        clock = launch.addingTimeInterval(1)
        _ = try model.setProjectName("Renamed", in: model.links[0].id)
        #expect(model.storageError == nil)
        #expect(try Data(contentsOf: directory.url.appendingPathComponent("links.v2-1900000001.json")) == fixture)
        #expect(try Data(contentsOf: taken) == Data("not the links".utf8))
        #expect(try version(of: url) == SessionLinkDocument.currentVersion)
        // One copy is enough: later saves make no other.
        try model.setProjectName("Renamed again", in: model.links[0].id)
        #expect(try files(in: directory) == ["links.json", "links.v2-1900000000.json", "links.v2-1900000001.json"])
    }

    @Test func anOlderFileThatIsGoneLeavesNothingToKeep() throws {
        let directory = try TestDirectory()
        let store = SessionLinkFile(url: directory.url.appendingPathComponent("links.json"))
        // The person moved the file away after it was read: the save goes on without a copy.
        try store.keepOlderLayout(2, now: launch)
        #expect(try files(in: directory).isEmpty)
    }
}
