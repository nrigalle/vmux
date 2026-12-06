import Foundation
import Testing
@testable import CmuxTrace

/// The first launch with history over a copy of a person's saved teams: every entry of the live
/// file and of the copies earlier layouts left beside it is in the team's history or live log
/// afterwards, and a second launch loses and doubles nothing. `REAL_TEAM_STATE_COPY` names a
/// folder of copies of `teams-<bundle>.json` and its `.v<N>-<time>.json` copies; the test copies
/// it again into its own folder and never writes the one it is given. Skipped without it.
@MainActor
@Suite("Real saved teams migrate")
struct RealTeamStateMigrationTests {
    nonisolated static let source = ProcessInfo.processInfo.environment["REAL_TEAM_STATE_COPY"]

    /// Every entry id of every team the files hold, settled ones apart from those on their way.
    private struct Expected {
        var settled: [UUID: Set<String>] = [:]
        var unresolvedInLive: [UUID: Set<String>] = [:]
        var unresolvedElsewhere: [UUID: Set<String>] = [:]
    }

    @Test(.enabled(if: source != nil))
    func everyEntryOfTheRealFilesIsKeptByTheFirstLaunchWithHistory() async throws {
        let source = URL(fileURLWithPath: try #require(Self.source), isDirectory: true)
        let directory = try TestDirectory()
        let names = try FileManager.default.contentsOfDirectory(atPath: source.path).filter { $0.hasPrefix("teams-") && $0.hasSuffix(".json") }
        let originals = try names.map { try Data(contentsOf: source.appendingPathComponent($0)) }
        for name in names {
            try FileManager.default.copyItem(at: source.appendingPathComponent(name), to: directory.url.appendingPathComponent(name))
        }
        let isCopy = { (name: String) in name.range(of: #"\.v[0-9]+-[0-9]+\.json$"#, options: .regularExpression) != nil }
        let liveName = try #require(names.first { !isCopy($0) && !$0.hasSuffix(".older-file.json") })
        let liveFile = directory.url.appendingPathComponent(liveName)
        let historyFolder = directory.url.appendingPathComponent("team-history", isDirectory: true)

        var expected = Expected()
        for name in names where name == liveName || isCopy(name) {
            guard case let .links(teams, _) = SessionLinkFile(url: directory.url.appendingPathComponent(name)).read() else {
                Issue.record("\(name) could not be read")
                continue
            }
            for team in teams {
                for message in team.log {
                    if !message.isUnresolved {
                        expected.settled[team.id, default: []].insert(message.id)
                    } else if name == liveName {
                        expected.unresolvedInLive[team.id, default: []].insert(message.id)
                    } else {
                        expected.unresolvedElsewhere[team.id, default: []].insert(message.id)
                    }
                }
            }
        }

        let first = TraceLinksModel(fileURL: liveFile, historyFolder: historyFolder)
        await first.historySaved()
        let kept = { (model: TraceLinksModel, team: UUID) -> Set<String> in
            Set((model.history[team]?.log ?? []).map(\.id) + (model.link(team)?.log ?? []).map(\.id))
        }
        var missing: [String] = []
        for (team, ids) in expected.settled {
            let lost = ids.subtracting(kept(first, team))
            if !lost.isEmpty { missing.append("\(team): \(lost.count) settled") }
        }
        for (team, ids) in expected.unresolvedInLive {
            let lost = ids.subtracting(kept(first, team))
            if !lost.isEmpty { missing.append("\(team): \(lost.count) on their way") }
        }
        // A team that only earlier layouts' copies hold has ended: what was on its way there is
        // kept too, cancelled.
        let liveTeams = Set(first.links.map(\.id))
        for (team, ids) in expected.unresolvedElsewhere where !liveTeams.contains(team) {
            let lost = ids.subtracting(kept(first, team))
            if !lost.isEmpty { missing.append("\(team): \(lost.count) on their way in a copy of a team that ended") }
            #expect(first.history[team]?.log.filter { ids.contains($0.id) }.allSatisfy { !$0.isUnresolved } == true)
        }
        #expect(missing.isEmpty, "\(missing)")
        // An entry of a running team that only a copy saw on its way, and that the live file
        // does not hold, settled after that copy and was trimmed from the live file: its settled
        // version is lost. It is counted and reported.
        let staleOnly = expected.unresolvedElsewhere.filter { liveTeams.contains($0.key) }.reduce(0) { count, entry in
            count + entry.value.subtracting(kept(first, entry.key)).count
        }

        // Every team of the files reads, live or past, with its posts.
        let teams = Set(expected.settled.keys).union(expected.unresolvedInLive.keys)
        #expect(teams.allSatisfy { first.team($0) != nil })
        let posts = { (model: TraceLinksModel) -> [UUID: Int] in
            Dictionary(uniqueKeysWithValues: teams.map { team in (team, model.chat(of: team).threads.values.reduce(0) { $0 + $1.posts.count }) })
        }
        let firstPosts = posts(first)
        let historyEntries = first.history.values.reduce(0) { $0 + $1.log.count }

        // A second launch reads the same: nothing lost, nothing doubled.
        let second = TraceLinksModel(fileURL: liveFile, historyFolder: historyFolder)
        await second.historySaved()
        #expect(second.history.mapValues(\.log.count) == first.history.mapValues(\.log.count))
        #expect(posts(second) == firstPosts)
        #expect(Set(second.links.map(\.id)) == Set(first.links.map(\.id)))
        print("REAL_STATE files=\(names.count) teams=\(teams.count) live=\(first.links.count) past=\(first.pastTeams.count) "
            + "settled=\(expected.settled.values.reduce(0) { $0 + $1.count }) onTheirWay=\(expected.unresolvedInLive.values.reduce(0) { $0 + $1.count }) "
            + "staleCopyOnly=\(staleOnly) historyEntries=\(historyEntries) posts=\(firstPosts.values.reduce(0, +))")
        // The folder it was given is unchanged.
        #expect(try names.map { try Data(contentsOf: source.appendingPathComponent($0)) } == originals)
    }
}
