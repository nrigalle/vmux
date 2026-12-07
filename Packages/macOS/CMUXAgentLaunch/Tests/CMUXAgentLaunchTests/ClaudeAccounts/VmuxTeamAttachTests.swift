import CMUXAgentLaunch
import CryptoKit
import Darwin
import Foundation
import Testing

/// `cmux team attach` (7 Dec 2026): a folder team run by its scripts is bound to the team
/// mechanism without writing in its folder. Each test has the counter-example it must catch: a
/// seat mapped to the wrong pane, a second attach that appends again, a detach that leaves a
/// file, a Vmux file written in the team folder, a ledger event the store cannot parse, an
/// unknown team half-attached, a mailbox line delivered twice or lost. Scratch folders only;
/// CPU only: file and string work.
@Suite("VmuxTeamAttach")
struct VmuxTeamAttachTests {
    // MARK: Fixtures

    /// A folder team laid out as the scripts lay it out, under a scratch folder: team.toml,
    /// state/ledger.tsv with all nine events, state/ledger.lock, CLAUDE.md, seat folders with
    /// mailboxes. The store root is a sibling that does not exist yet.
    struct Team {
        let base: String
        var folder: String { base + "/team" }
        var root: String { base + "/store" }
        var config: String { folder + "/team.toml" }

        /// Makes the team; `toml` replaces the team file's text.
        init(toml: String? = nil) throws {
            base = VmuxTeamFolder.canonical(NSTemporaryDirectory() + "vmux-attach-\(UUID().uuidString)")
            let fm = FileManager.default
            for seat in ["LEAD-A", "B1", "B2", "B3", "B4"] {
                try fm.createDirectory(atPath: folder + "/seats/" + seat, withIntermediateDirectories: true)
                try Data("07:00:00Z from LEAD-A | hello \(seat)\n".utf8).write(to: URL(fileURLWithPath: folder + "/seats/\(seat)/MAILBOX.md"))
            }
            try fm.createDirectory(atPath: folder + "/state", withIntermediateDirectories: true)
            try Data(Self.ledger.utf8).write(to: URL(fileURLWithPath: folder + "/state/ledger.tsv"))
            try Data().write(to: URL(fileURLWithPath: folder + "/state/ledger.lock"))
            try Data("# Team rules\n".utf8).write(to: URL(fileURLWithPath: folder + "/CLAUDE.md"))
            let text = toml ?? """
            [team]
            name = "Demo team"
            folder = "\(folder)"
            lead = "LEAD-A"

            [seats]
            ignore = '^(?:TOOL: .+|.+\\.[A-Za-z]{1,5}|[A-Z][A-Z0-9-]*-STOPPED|OWNER)$'
            """
            try Data(text.utf8).write(to: URL(fileURLWithPath: config))
        }

        /// A ledger with every event the folder teams write: spec, start, staged, cleared,
        /// held, landed, decide, decided, dropped.
        static let ledger = [
            "2026-12-07T07:00:00Z\tu1\tLEAD-A\tspec\t-\t-\tbuilder=B1 checkers=B2 first unit",
            "2026-12-07T07:01:00Z\tu1\tB1\tstart\t-\t-\t-",
            "2026-12-07T07:02:00Z\tu1\tB1\tstaged\tabc123\tseats/B1/RESULT.md\tone line",
            "2026-12-07T07:03:00Z\tu1\tB2\theld\tabc123\t-\tnot yet",
            "2026-12-07T07:04:00Z\tu1\tB1\tstaged\tdef456\tseats/B1/RESULT.md\tfixed",
            "2026-12-07T07:05:00Z\tu1\tB2\tcleared\tdef456\t-\tok",
            "2026-12-07T07:06:00Z\tu1\tLEAD-A\tlanded\tdef456\t-\tin main",
            "2026-12-07T07:07:00Z\tu2\tLEAD-A\tspec\t-\t-\tbuilder=B2 checkers=LEAD-A lander=- second",
            "2026-12-07T07:08:00Z\tu2\tB2\tdecide\t-\t-\twhich way?",
            "2026-12-07T07:09:00Z\tu2\tLEAD-A\tdecided\t-\t-\tthis way",
            "2026-12-07T07:10:00Z\tu3\tLEAD-A\tspec\t-\t-\tbuilder=B3 checkers=LEAD-A lander=- third",
            "2026-12-07T07:11:00Z\tu3\tLEAD-A\tdropped\t-\t-\tnot needed",
            "2026-12-07T07:12:00Z\tu4\tLEAD-A\tspec\t-\t-\tbuilder=B3 checkers=LEAD-A lander=- fourth",
            "2026-12-07T07:13:00Z\tu4\tB3\tstart\t-\t-\t-",
        ].joined(separator: "\n") + "\n"

        /// Removes everything.
        func remove() { try? FileManager.default.removeItem(atPath: base) }
    }

    /// A recorded `system.tree` answer: the team's workspace with its lead and three seats, a
    /// viewer tab (`PLAN.md`), the owner's own pane, a seat title on two panes, a pane with no
    /// seat folder, a pane of an older app without stable id, and a seat title in another
    /// workspace.
    static func tree() -> [String: Any] {
        func surface(_ n: Int, _ title: String, stable: Bool = true, tty: String? = nil) -> [String: Any] {
            var item: [String: Any] = ["id": String(format: "00000000-0000-0000-0000-%012d", n), "ref": "surface:\(n)", "type": "terminal", "title": title, "tty": tty ?? "ttys\(String(format: "%03d", n))"]
            if stable { item["stable_surface_id"] = String(format: "AAAAAAAA-0000-0000-0000-%012d", n) }
            return item
        }
        let team: [String: Any] = ["id": "WS-1", "title": "Demo team", "panes": [
            ["surfaces": [surface(1, "LEAD-A"), surface(2, "B1")]],
            ["surfaces": [surface(3, "B2"), surface(4, "B3"), surface(5, "PLAN.md")]],
            ["surfaces": [surface(6, "OWNER"), surface(7, "B4"), surface(8, "B4")]],
            ["surfaces": [surface(9, "C9"), surface(10, "B5", stable: false)]],
        ]]
        let other: [String: Any] = ["id": "WS-2", "title": "Other team", "panes": [["surfaces": [surface(11, "B1")]]]]
        return ["windows": [["workspaces": [team, other]]]]
    }

    /// Every file and folder under `path`: relative path, size, modification time and SHA-256
    /// of its bytes, one line each (folders too); "absent" for a missing path. O(bytes).
    static func checksum(_ path: String) -> String {
        guard FileManager.default.fileExists(atPath: path) else { return "absent" }
        var lines: [String] = []
        let items = (FileManager.default.subpaths(atPath: path) ?? []).sorted()
        for item in items {
            let full = path + "/" + item
            let attributes = (try? FileManager.default.attributesOfItem(atPath: full)) ?? [:]
            let stamp = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let bytes = FileManager.default.contents(atPath: full) ?? Data()
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            lines.append("\(item)\t\(attributes[.type] ?? "")\t\(bytes.count)\t\(stamp)\t\(digest)")
        }
        return lines.joined(separator: "\n")
    }

    /// A checksum's lines with the modification time of folders dropped: a folder's time moves
    /// whenever a file in it is replaced by atomic rename, its files' bytes are what count.
    static func withoutFolderTimes(_ text: String) -> [String] {
        text.split(separator: "\n").map { line in
            let cells = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard cells.count == 5, cells[1] == "NSFileTypeDirectory" else { return String(line) }
            return [cells[0], cells[1], cells[2], cells[4]].joined(separator: "\t")
        }
    }

    /// The plan of the fixture team, required to succeed.
    static func plan(_ team: Team, lead: String? = nil) throws -> VmuxTeamAttach.Plan {
        let config = try VmuxTeamConfig(contentsOf: team.config)
        let panes = VmuxTeamAttach.panes(fromTree: tree(), kinds: ["ttys003": "codex"])
        return try VmuxTeamAttach.plan(config: config, configPath: team.config, root: team.root, panes: panes,
                                       facts: .read(folder: team.folder), lead: lead).get()
    }

    // MARK: Mapping

    /// Every seat maps to its own pane, the way the scripts find it: the lead by its title,
    /// viewer tabs and the owner's pane ignored, a doubled title, a pane without seat folder
    /// and a pane without stable id left out with the reason, another workspace never read.
    @Test func attachMapsEverySeatToItsPane() throws {
        let team = try Team()
        defer { team.remove() }
        let plan = try Self.plan(team)
        #expect(plan.lead.seat == "LEAD-A" && plan.lead.pane.ref == "surface:1")
        #expect(plan.seats.map { "\($0.seat)=\($0.pane.ref)" } == ["B1=surface:2", "B2=surface:3", "B3=surface:4"])
        #expect(plan.seats.first { $0.seat == "B2" }?.pane.kind == "codex")
        #expect(plan.skipped.contains { $0.hasPrefix("B4 surface:7: 2 panes") } && plan.skipped.contains { $0.hasPrefix("C9 surface:9: no seat folder") })
        #expect(plan.skipped.contains { $0.hasPrefix("B5 surface:10:") } && !plan.skipped.contains { $0.contains("OWNER") || $0.contains("PLAN") })

        let applied = try VmuxTeamAttach.apply(plan, when: "2026-12-07T08:00:00Z")
        #expect(applied.rows == 4 && applied.records == 4)
        let found = VmuxTeamFolder.at(team.folder, root: team.root)
        #expect(found.layout == .attached && found.folder == team.folder && found.ledger == team.folder + "/state/ledger.tsv")
        #expect(found.state.hasPrefix(team.root + "/") && found.ledgerLead == "LEAD-A")
        let snapshot = try #require(found.readSnapshot())
        #expect(snapshot.lead?.seat == "LEAD-A" && snapshot.lead?.stableSurfaceID == "AAAAAAAA-0000-0000-0000-000000000001")
        #expect(snapshot.seats.map(\.seat).sorted() == ["B1", "B2", "B3"] && snapshot.seats.allSatisfy { $0.parent == "LEAD-A" })
        for (seat, n) in [("LEAD-A", 1), ("B1", 2), ("B2", 3), ("B3", 4)] {
            let record = try #require(VmuxTeamFolder.paneRecord(root: team.root, stableSurfaceID: String(format: "AAAAAAAA-0000-0000-0000-%012d", n)))
            #expect(record.seat == seat && record.folder == team.folder && record.teamID == found.id)
            #expect(VmuxTeamFolder.at(record.folder, root: team.root) == found)
        }
    }

    /// A lead given with `--lead` (a lead seat renamed after the team file was written, as
    /// LEAD-2 of a file that says LEAD) is the lead everywhere: the store reads the ledger with
    /// it and the center addresses the lead's digests to it, so they reach the mapped pane.
    @Test func givenLeadIsTheLeadEverywhere() throws {
        let team = try Team()
        defer { team.remove() }
        let plan = try Self.plan(team, lead: "B1")
        #expect(plan.lead.seat == "B1" && !plan.seats.contains { $0.seat == "B1" })
        _ = try VmuxTeamAttach.apply(plan, when: "2026-12-07T08:00:00Z")
        let found = VmuxTeamFolder.at(team.folder, root: team.root)
        #expect(found.attachment?.lead == "B1" && found.ledgerLead == "B1")
        let snapshot = try #require(found.readSnapshot())
        #expect(snapshot.lead?.seat == "B1" && snapshot.seats.allSatisfy { $0.parent == "B1" })
    }

    /// The ledger the store reads is the folder's, and every event the folder teams write
    /// parses: landed, decide, decided and dropped included, the snapshot equal to the replay.
    @Test func extraLedgerEventsParse() throws {
        let team = try Team()
        defer { team.remove() }
        _ = try VmuxTeamAttach.apply(try Self.plan(team), when: "2026-12-07T08:00:00Z")
        let found = VmuxTeamFolder.at(team.folder, root: team.root)
        let snapshot = try #require(found.readSnapshot())
        let replay = VmuxLedger.replay(try VmuxLedger.parse(Team.ledger), lead: "LEAD-A")
        let restored = snapshot.ledger(command: replay.command)
        #expect(restored.openUnits == replay.openUnits)
        let phases = ["u1", "u2", "u3", "u4"].compactMap { replay.units[$0].map(replay.phase) }
        #expect(phases == ["landed", "spec", "dropped", "started"], "phases \(phases)")
        #expect(restored.units["u2"]?.closed == replay.units["u2"]?.closed && restored.units["u4"]?.closed == "")
    }

    // MARK: Idempotence, undo, the folder untouched

    /// A second attach writes nothing: no registry row, no record, the same bytes.
    @Test func attachIsIdempotent() throws {
        let team = try Team()
        defer { team.remove() }
        let plan = try Self.plan(team)
        _ = try VmuxTeamAttach.apply(plan, when: "2026-12-07T08:00:00Z")
        let first = Self.withoutFolderTimes(Self.checksum(team.root)).filter { !$0.hasPrefix(VmuxTeamAttachment.id(folder: team.folder) + "/snapshot.json") }
        let again = try VmuxTeamAttach.apply(try Self.plan(team), when: "2026-12-07T08:05:00Z")
        #expect(again.rows == 0 && again.records == 0 && again.replaced.isEmpty)
        let second = Self.withoutFolderTimes(Self.checksum(team.root)).filter { !$0.hasPrefix(VmuxTeamAttachment.id(folder: team.folder) + "/snapshot.json") }
        #expect(first == second)
    }

    /// Detach restores the store root exactly: the folders attach made are gone, a record of
    /// another team it replaced is back byte for byte, records of other panes untouched.
    @Test func detachRestoresTheRootExactly() throws {
        let team = try Team()
        defer { team.remove() }
        try FileManager.default.createDirectory(atPath: team.root + "/by-pane", withIntermediateDirectories: true)
        let foreign = "ABCDEF\t\(team.root)/ABCDEF\tLEAD\t-\n"
        try Data(foreign.utf8).write(to: URL(fileURLWithPath: team.root + "/by-pane/AAAAAAAA-0000-0000-0000-000000000001"))
        try Data("X\t/elsewhere\tZ\t-\n".utf8).write(to: URL(fileURLWithPath: team.root + "/by-pane/BBBB"))
        let before = Self.checksum(team.root)
        let applied = try VmuxTeamAttach.apply(try Self.plan(team), when: "2026-12-07T08:00:00Z")
        #expect(applied.replaced == ["LEAD-A (was team ABCDEF)"])
        #expect(VmuxTeamFolder.paneRecord(root: team.root, stableSurfaceID: "AAAAAAAA-0000-0000-0000-000000000001")?.folder == team.folder)
        let detached = try #require(try VmuxTeamAttach.detach(folder: team.folder, root: team.root))
        #expect(detached.records == 3 && detached.restored == 1)
        // Modification times of the root's own folders move when entries come and go; contents must not.
        func contents(_ text: String) -> [String] { text.split(separator: "\n").map { $0.split(separator: "\t").enumerated().filter { $0.offset != 3 }.map(\.element).joined(separator: "\t") } }
        #expect(contents(Self.checksum(team.root)) == contents(before))
        #expect(try VmuxTeamAttach.detach(folder: team.folder, root: team.root) == nil)

        // From no root at all, detach leaves no root at all.
        let fresh = try Team()
        defer { fresh.remove() }
        _ = try VmuxTeamAttach.apply(try Self.plan(fresh), when: "2026-12-07T08:00:00Z")
        _ = try VmuxTeamAttach.detach(folder: fresh.folder, root: fresh.root)
        #expect(Self.checksum(fresh.root) == "absent")
    }

    /// Nothing is written in the team folder by attach, a second attach, the app's needs-now
    /// write, or detach: every file's size, time and bytes are the same.
    @Test func nothingWrittenInTheFolder() throws {
        let team = try Team()
        defer { team.remove() }
        let before = Self.checksum(team.folder)
        _ = try VmuxTeamAttach.apply(try Self.plan(team), when: "2026-12-07T08:00:00Z")
        _ = try VmuxTeamAttach.apply(try Self.plan(team), when: "2026-12-07T08:01:00Z")
        let found = VmuxTeamFolder.at(team.folder, root: team.root)
        try found.update(needsNow: ["- B1 idle 3m, owes u4 [B1|idle-owes|u4]"]) { _ in VmuxTeamFolder.Rows() }
        #expect(found.readSnapshot()?.needsNow.count == 1)
        #expect(Self.checksum(team.folder) == before)
        _ = try VmuxTeamAttach.detach(folder: team.folder, root: team.root)
        #expect(Self.checksum(team.folder) == before)
        #expect(VmuxTeamFolder.at(team.folder, root: team.root).layout == .named)
    }

    // MARK: Refusals

    /// An unknown or incomplete team is refused with the reason, and nothing is written.
    @Test func unknownTeamIsRefusedWithTheReason() throws {
        let team = try Team()
        defer { team.remove() }
        let panes = VmuxTeamAttach.panes(fromTree: Self.tree())
        func refusal(_ config: VmuxTeamConfig, facts: VmuxTeamAttach.FolderFacts? = nil, lead: String? = nil) -> String {
            switch VmuxTeamAttach.plan(config: config, configPath: team.config, root: team.root, panes: panes, facts: facts ?? .read(folder: team.folder), lead: lead) {
            case .success: return "attached"
            case .failure(let why): return why.description
            }
        }
        let good = try VmuxTeamConfig(contentsOf: team.config)
        var noName = good
        noName.values["team.name"] = nil
        #expect(refusal(noName).contains("names no team ([team] name"))
        var unknown = good
        unknown.values["team.name"] = "Nobody team"
        #expect(refusal(unknown) == "no workspace is named exactly 'Nobody team' ([team] name of \(team.config))")
        #expect(refusal(good, facts: .init(seatFolders: ["LEAD-A"], hasLedger: false)).contains("has no state/ledger.tsv"))
        #expect(refusal(good, lead: "ZED").contains("no pane titled 'ZED'"))
        #expect(refusal(good, lead: "B5").contains("the lead pane 'B5' cannot be mapped"))
        #expect(Self.checksum(team.root) == "absent")
    }

    // MARK: Plan and hooks

    /// The plan is the team file's `[team] plan`, else the folder's plan.md, else one in the
    /// store; with none, the plan line says so and names team_plan. The lead's context carries
    /// the owner's flexibility line; a seat's protocol defers to the team's own CLAUDE.md.
    @Test func planAndHooksOfAnAttachedTeam() throws {
        let team = try Team()
        defer { team.remove() }
        _ = try VmuxTeamAttach.apply(try Self.plan(team), when: "2026-12-07T08:00:00Z")
        var found = VmuxTeamFolder.at(team.folder, root: team.root)
        #expect(found.plan == found.state + "/plan.md")
        let environment = ["VMUX_TEAMS_DIR": team.root, "HOME": team.base]
        let lead = try #require(VmuxTeamHook.pane(environment: environment.merging(["CMUX_STABLE_SURFACE_ID": "AAAAAAAA-0000-0000-0000-000000000001"]) { $1 }))
        #expect(lead.role == .lead && lead.seat == "LEAD-A")
        let prompt = VmuxTeamHook.respond(verb: "prompt", input: Data("{}".utf8), environment: environment.merging(["CMUX_STABLE_SURFACE_ID": "AAAAAAAA-0000-0000-0000-000000000001"]) { $1 })
        #expect(prompt.contains("VMUX TEAM plan: no plan file yet; write one with team_plan"))
        let context = VmuxTeamHook.context(lead, source: "compact", environment: environment)
        #expect(context.contains("The plan is yours: rewrite it with team_plan whenever the person or the facts change it."))
        let helper = try #require(VmuxTeamHook.pane(environment: environment.merging(["CMUX_STABLE_SURFACE_ID": "AAAAAAAA-0000-0000-0000-000000000002"]) { $1 }))
        let rules = VmuxTeamHook.context(helper, source: "startup", environment: environment)
        #expect(helper.role == .helper && rules.contains("You report to LEAD-A") && rules.hasSuffix("9 TEAM RULES. Read ../../CLAUDE.md from your folder first; where it differs, it wins."))
        #expect(rules.utf16.count <= VmuxTeamHook.protocolLimit)

        try Data("Ship it\n- [x] one\n- [ ] two\n".utf8).write(to: URL(fileURLWithPath: team.folder + "/plan.md"))
        found = VmuxTeamFolder.at(team.folder, root: team.root)
        #expect(found.plan == team.folder + "/plan.md" && found.currentSnapshot()?.plan?.head == "Ship it")
        let named = try Team(toml: "[team]\nname = \"Demo team\"\nfolder = \"FOLDER\"\nlead = \"LEAD-A\"\nplan = \"docs/PLAN-X.md\"\n")
        defer { named.remove() }
        try Data("[team]\nname = \"Demo team\"\nfolder = \"\(named.folder)\"\nlead = \"LEAD-A\"\nplan = \"docs/PLAN-X.md\"\n".utf8).write(to: URL(fileURLWithPath: named.config))
        _ = try VmuxTeamAttach.apply(try Self.plan(named), when: "2026-12-07T08:00:00Z")
        #expect(VmuxTeamFolder.at(named.folder, root: named.root).plan == named.folder + "/docs/PLAN-X.md")
    }

    // MARK: Mail relay

    /// A relay pass on a fixture seat, posting into `posted`.
    static func relay(_ team: Team, seat: String = "B1", now: Double = Date().timeIntervalSince1970 + 60, posted: inout [VmuxTeamMailRelay.Batch], fail: String? = nil) -> VmuxTeamMailRelay.Outcome {
        VmuxTeamMailRelay.relay(seat: seat, folder: team.folder, now: now) { batch in
            posted.append(batch)
            return fail
        }
    }

    /// The scripts' checkpoint of a seat, as their loader reads it.
    static func checkpoint(_ team: Team, _ seat: String) -> [String: Any] {
        let data = FileManager.default.contents(atPath: team.folder + "/state/ping-locks/\(seat).json") ?? Data()
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    /// Appends one mailbox line the way notify.sh writes it.
    static func mail(_ team: Team, _ seat: String, _ text: String) throws {
        let handle = try #require(FileHandle(forWritingAtPath: team.folder + "/seats/\(seat)/MAILBOX.md"))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("07:30:00Z from LEAD-A | \(text)\n".utf8))
        try handle.close()
    }

    /// A new line is delivered once, then never again; the scripts' mark moves past it with
    /// only the keys their loader takes, so their sweep never types it.
    @Test func newMailboxLineDeliveredOnce() throws {
        let team = try Team()
        defer { team.remove() }
        var posted: [VmuxTeamMailRelay.Batch] = []
        let first = Self.relay(team, posted: &posted)
        #expect(first == .delivered(try #require(posted.first)))
        #expect(posted.first?.lines == 1...1 && posted.first?.sender == "LEAD-A" && posted.first?.body.hasPrefix("You are B1. Read line 1 of \(team.folder)/seats/B1/MAILBOX.md.") == true)
        try Self.mail(team, "B1", "do the thing")
        #expect(Self.relay(team, posted: &posted) == .delivered(posted[1]) && posted[1].lines == 2...2 && posted[1].body.hasSuffix("| do the thing"))
        let third = Self.relay(team, posted: &posted)
        #expect(third == .nothing && posted.count == 2, "third pass: \(third)")
        let mark = Self.checkpoint(team, "B1")
        #expect(Set(mark.keys).isSubset(of: ["failures", "last_attempt", "last_blocker", "attempt", "confirmed"]))
        #expect((mark["confirmed"] as? [String: Any])?["lines"] as? Int == 2 && mark["attempt"] is NSNull)
        #expect((try? String(contentsOfFile: team.folder + "/state/read-mark/B1", encoding: .utf8)) == "2\n")
    }

    /// No line is relayed while another path delivers it: a young mailbox (its waker may still
    /// start), the sweep's lock, a ledger wake waiting, a typed attempt waiting for its proof.
    /// A stale attempt is taken over; a failed post moves nothing.
    @Test func relayDefersToTheScriptsAndLosesNothing() throws {
        let team = try Team()
        defer { team.remove() }
        var posted: [VmuxTeamMailRelay.Batch] = []
        #expect(Self.relay(team, now: Date().timeIntervalSince1970, posted: &posted) == .young)
        try FileManager.default.createDirectory(atPath: team.folder + "/state/ping-locks", withIntermediateDirectories: true)
        let sweep = open(team.folder + "/state/ping-locks/B1", O_CREAT | O_RDWR, 0o644)
        #expect(flock(sweep, LOCK_EX) == 0)
        if case .busy(let why) = Self.relay(team, posted: &posted) { #expect(why.contains("sweep")) } else { Issue.record("relayed under the sweep's lock") }
        close(sweep)
        let waker = open(team.folder + "/state/ledger-wake-B1.lock", O_CREAT | O_RDWR, 0o644)
        #expect(flock(waker, LOCK_EX) == 0)
        if case .busy(let why) = Self.relay(team, posted: &posted) { #expect(why.contains("ledger wake")) } else { Issue.record("relayed under a ledger wake") }
        close(waker)
        let now = Date().timeIntervalSince1970
        let attempt: [String: Any] = ["failures": 0, "last_attempt": Int(now), "attempt": ["words": "You are B1. Read line 1", "surface": "surface:2", "end": ["lines": 1, "inode": 0, "device": 0, "offset": 0]],
                                      "confirmed": ["lines": 0, "inode": 0, "device": 0, "offset": 0]]
        try JSONSerialization.data(withJSONObject: attempt).write(to: URL(fileURLWithPath: team.folder + "/state/ping-locks/B1.json"))
        if case .busy(let why) = Self.relay(team, now: now + 60, posted: &posted) { #expect(why.contains("typed wake")) } else { Issue.record("relayed over a typed attempt") }
        #expect(posted.isEmpty)
        #expect(Self.relay(team, now: now + VmuxTeamMailRelay.staleAttempt + 1, posted: &posted, fail: "journal full") == .failed("journal full"))
        #expect((Self.checkpoint(team, "B1")["confirmed"] as? [String: Any])?["lines"] as? Int == 0)
        #expect(Self.relay(team, now: now + VmuxTeamMailRelay.staleAttempt + 1, posted: &posted).isDelivered && posted.last?.lines == 1...1)
    }

    /// Lines a typed ledger wake already covered (SUBMITTED after the mailbox's last write) are
    /// confirmed without a message: the seat is not told twice.
    @Test func linesCoveredByALedgerWakeAreNotSentAgain() throws {
        let team = try Team()
        defer { team.remove() }
        let later = ISO8601DateFormatter().string(from: Date().addingTimeInterval(5))
        try Data("\(later)\tB1\tu1\tstart\tSUBMITTED\n".utf8).write(to: URL(fileURLWithPath: team.folder + "/state/ledger-wakes.log"))
        var posted: [VmuxTeamMailRelay.Batch] = []
        #expect(Self.relay(team, posted: &posted) == .covered(1...1) && posted.isEmpty)
        #expect((Self.checkpoint(team, "B1")["confirmed"] as? [String: Any])?["lines"] as? Int == 1)
    }

    /// The body names every new line and quotes the newest, cut to its budget.
    @Test func relayBodyStaysSmall() {
        let text = (1...300).map { "07:00:00Z from LEAD-A | line \($0) " + String(repeating: "x", count: 500) }.joined(separator: "\n") + "\n"
        let body = VmuxTeamMailRelay.body(seat: "B1", mailbox: "/t/seats/B1/MAILBOX.md", lines: 4...303, text: text)
        #expect(body.hasPrefix("You are B1. Read lines 4 through 303 of /t/seats/B1/MAILBOX.md.\n("))
        #expect(body.count <= VmuxTeamMailRelay.quoted + 200 && body.hasSuffix("…"))
    }
}

extension VmuxTeamMailRelay.Outcome {
    /// Whether the pass delivered a batch.
    var isDelivered: Bool {
        if case .delivered = self { return true }
        return false
    }
}
