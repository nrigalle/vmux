import CMUXAgentLaunch
import Foundation
import Testing

/// Gates G1-G3 of the team design (DESIGN.md §3, unit 3): each refusal from its counter-example,
/// and the case that must pass next to it, so a gate that refuses everything fails too. Pure:
/// file facts are given, nothing is read from disk. CPU only, well under a second.
@Suite("VmuxTeamGates")
struct VmuxTeamGatesTests {
    static let hashA = String(repeating: "a", count: 64)
    static let hashB = String(repeating: "b", count: 64)
    static let spec = VmuxLedgerLine(when: "2026-12-06T12:00:00Z", unit: "u", seat: "LEAD", event: "spec", digest: "-", proof: "-", note: "builder=A checkers=B lander=- task")
    static let start = VmuxLedgerLine(when: "2026-12-06T12:01:00Z", unit: "u", seat: "A", event: "start", digest: "-", proof: "-", note: "-")

    /// A staged line of A on unit u with the given proof and note.
    static func staged(proof: String = "seats/A/REPORT.md", note: String = "done") -> VmuxLedgerLine {
        VmuxLedgerLine(when: "2026-12-06T12:05:00Z", unit: "u", seat: "A", event: "staged", digest: hashA, proof: proof, note: note)
    }

    /// A proof file's facts: by default a good one in A's seat folder, written after the start.
    static func file(path: String = "/t/seats/A/REPORT.md", size: UInt64? = 120, modified: Double? = nil, sha: String? = hashA) -> VmuxTeamProofFile {
        let after = VmuxTeamSeats.epoch("2026-12-06T12:03:00Z") ?? 0
        return VmuxTeamProofFile(path: path, size: size, modified: size == nil ? nil : (modified ?? after), sha256: size == nil ? nil : sha, folders: ["/t/seats/A", "/w/repo"])
    }

    // MARK: G1 done

    @Test("Counter-examples (G1): a stage with no proof, a missing, outside, empty, stale or unreadable proof is refused; a good one passes")
    func stageNeedsItsProof() throws {
        let ledger = VmuxLedger.replay([Self.spec, Self.start], lead: "LEAD")
        let begun = try #require(VmuxTeamSeats.epoch("2026-12-06T12:01:00Z"))
        let flaw = { (line: VmuxLedgerLine, file: VmuxTeamProofFile?) in ledger.stageProofFlaw(line, file: file) }
        #expect(flaw(Self.staged(proof: "-"), nil)?.hasPrefix("staged needs a proof file of A's") == true)
        #expect(flaw(Self.staged(), Self.file(size: nil)) == "proof /t/seats/A/REPORT.md does not exist: write it, then stage")
        #expect(flaw(Self.staged(), Self.file(path: "/t/seats/B/REPORT.md"))?.contains("lies outside A's folders (/t/seats/A, /w/repo)") == true)
        // A folder name that only starts like the seat's is another folder.
        #expect(flaw(Self.staged(), Self.file(path: "/t/seats/AB/REPORT.md"))?.contains("lies outside") == true)
        #expect(flaw(Self.staged(), Self.file(size: 0))?.contains("is empty") == true)
        #expect(flaw(Self.staged(), Self.file(modified: begun - 1)) == "proof /t/seats/A/REPORT.md was last written at 2026-12-06T12:00:59Z, before unit u started at 2026-12-06T12:01:00Z: write it for this unit, then stage")
        #expect(flaw(Self.staged(), Self.file(sha: nil)) == "proof /t/seats/A/REPORT.md could not be read")
        #expect(flaw(Self.staged(), Self.file()) == nil)
        #expect(flaw(Self.staged(), Self.file(path: "/w/repo/proof/run.log")) == nil, "the work folder counts")
        #expect(flaw(Self.staged(), Self.file(modified: begun)) == nil, "a file of the start's own second counts")
        // Never started: the spec's time is the start.
        let unstarted = VmuxLedger.replay([Self.spec], lead: "LEAD")
        #expect(unstarted.stageProofFlaw(Self.staged(), file: Self.file(modified: begun - 30)) == nil)
        #expect(unstarted.stageProofFlaw(Self.staged(), file: Self.file(modified: begun - 61))?.contains("before unit u started at 2026-12-06T12:00:00Z") == true)
    }

    @Test("Counter-example (G1): a clear after the staged proof changed or vanished is refused; unchanged passes; a stage the scripts wrote has no hash to hold")
    func clearNeedsTheStagedProof() throws {
        var ledger = VmuxLedger.replay([Self.spec, Self.start], lead: "LEAD")
        let note = VmuxLedger.noting(sha256: Self.hashA, in: "done")
        #expect(note == "done sha256=\(Self.hashA)")
        _ = ledger.apply(Self.staged(note: note))
        let unit = try #require(ledger.units["u"])
        #expect(unit.proof == "seats/A/REPORT.md" && unit.proofSHA256 == Self.hashA)
        let clear = VmuxLedgerLine(when: "2026-12-06T12:06:00Z", unit: "u", seat: "B", event: "cleared", digest: Self.hashA, proof: "-", note: "-")
        #expect(ledger.clearProofFlaw(clear, current: Self.hashA) == nil)
        #expect(ledger.clearProofFlaw(clear, current: Self.hashB) == "the staged proof seats/A/REPORT.md changed since staging (sha256 aaaaaaaaaaaa then, bbbbbbbbbbbb now): A stages it again, then check that hash")
        #expect(ledger.clearProofFlaw(clear, current: nil)?.contains("gone or unreadable now") == true)
        // Staged again: the new file's hash is the one held.
        _ = ledger.apply(Self.staged(note: VmuxLedger.noting(sha256: Self.hashB, in: note)))
        #expect(ledger.units["u"]?.proofSHA256 == Self.hashB)
        #expect(ledger.clearProofFlaw(clear, current: Self.hashB) == nil)
        // A note's own sha256= word is replaced, never kept next to the tool's.
        #expect(VmuxLedger.noting(sha256: Self.hashB, in: "x sha256=\(Self.hashA) y") == "x y sha256=\(Self.hashB)")
        #expect(VmuxLedger.noting(sha256: Self.hashB, in: "-") == "sha256=\(Self.hashB)")
        var scripts = VmuxLedger.replay([Self.spec, Self.start], lead: "LEAD")
        _ = scripts.apply(Self.staged(note: "done by ledger.sh"))
        #expect(scripts.units["u"]?.proofSHA256 == nil && scripts.clearProofFlaw(clear, current: Self.hashB) == nil)
    }

    @Test("Counter-example (G1): the builder never clears its own unit, even on a restored state that lists it as a checker")
    func builderNeverClears() {
        var unit = VmuxLedgerUnit(name: "u")
        unit.builder = "A"
        unit.checkers = ["A", "B"]
        unit.digest = Self.hashA
        unit.started = true
        let ledger = VmuxLedger(lead: "LEAD", units: ["u": unit], order: ["u"])
        let own = VmuxLedgerLine(when: "2026-12-06T12:06:00Z", unit: "u", seat: "A", event: "cleared", digest: Self.hashA, proof: "-", note: "-")
        #expect(ledger.refusal(own) == "A built unit u: a builder never clears or holds its own unit; one of its checkers does")
        var checker = own
        checker.seat = "B"
        #expect(ledger.refusal(checker) == nil)
    }

    @Test("A unit's staged proof and hash survive the snapshot; an older snapshot without them still decodes")
    func proofSurvivesTheSnapshot() throws {
        var ledger = VmuxLedger.replay([Self.spec, Self.start], lead: "LEAD")
        _ = ledger.apply(Self.staged(note: VmuxLedger.noting(sha256: Self.hashA, in: "done")))
        var snapshot = VmuxTeamSnapshot(ledgerLead: "LEAD")
        snapshot.keep(ledger)
        let again = try JSONDecoder().decode(VmuxTeamSnapshot.self, from: JSONEncoder().encode(snapshot))
        #expect(again.ledger().units["u"]?.proofSHA256 == Self.hashA)
        #expect(VmuxTeamSnapshot.currentVersion == 2, "a version-1 snapshot has no proof hashes: it must be rebuilt from the log")
        let old = try JSONDecoder().decode(VmuxLedgerUnit.self, from: Data(#"{"name":"u","what":"","asked":"","since":"","author":"","closed":"","lander":"","builder":"A","digest":"-","started":false,"checkers":[],"after":[],"openedAt":"","startedAt":"","verdicts":{}}"#.utf8))
        #expect(old.proof == nil && old.proofSHA256 == nil)
    }

    // MARK: G2 open

    @Test("A2 (G2): the memory floor is the team's own setting, else 10 %; the disk floor 15 GiB, raised by [floors] disk_gib, never lowered")
    func floorsDefaults() {
        #expect(VmuxTeamConfig(values: [:]).memoryFloor == 10)
        #expect(VmuxTeamConfig.parse("[floors]\nmemory_percent = 25\n").memoryFloor == 25)
        #expect(VmuxTeamConfig.parse("[watch]\nopen_floor_percent = 30\n").memoryFloor == 30)
        #expect(VmuxTeamConfig.parse("[floors]\nmemory_percent = 20\n[watch]\nopen_floor_percent = 30\n").memoryFloor == 20)
        #expect(VmuxTeamConfig.parse("[floors]\ndisk_gib = 40\n").diskFloorGiB == 40)
        #expect(VmuxTeamConfig.parse("[floors]\ndisk_gib = 5\n").diskFloorGiB == 15)
        #expect(VmuxTeamConfig(values: [:]).diskFloorGiB == 15)
        // This Mac with 7 seats: about 31 % free on each of the last 5 readings. A team on
        // defaults opens; one reading at the default floor refuses (5-reading trend rule kept).
        let floor = VmuxTeamConfig(values: [:]).memoryFloor
        let open = { (live: Int, trend: [Int]) in VmuxTeamLaunch.openRefusal(liveFree: live, trend: trend, memoryFloor: floor, freeDiskGiB: 47, diskFloorGiB: 15) }
        #expect(open(31, [30, 31, 29, 33, 31]) == nil)
        #expect(open(31, [30, 31, 10, 33, 31]) == "free memory 31 % now, lowest of the last 5 readings 10 %; it must be above the 10 % floor (team.toml [watch] open_floor_percent, default 10; [floors] memory_percent overrides it)")
        #expect(open(10, [30, 31]) != nil)
    }

    @Test("Counter-example (G2, TEAM-REVIEW 5): a name whose recorded pane is live or not proven gone does not open again")
    func nameHeldByAPane() {
        let held = VmuxTeamSeat(seat: "R3", workspaceID: "W", surfaceID: "S", surfaceRef: "surface:42", stableSurfaceID: "-", role: "-", model: "m", account: "-", session: "-", openedAt: "t")
        #expect(VmuxTeamSeats.nameRefusal(seat: "R3", recorded: nil, probe: .live) == nil)
        #expect(VmuxTeamSeats.nameRefusal(seat: "R3", recorded: held, probe: .gone) == nil)
        #expect(VmuxTeamSeats.nameRefusal(seat: "R3", recorded: held, probe: .live) == "it already has a pane, surface:42: close it first (cmux team close R3) or open another name")
        #expect(VmuxTeamSeats.nameRefusal(seat: "R3", recorded: held, probe: .unknown("timeout"))?.hasPrefix("its recorded pane surface:42 is not proven gone (timeout)") == true)
    }

    // MARK: G3 close

    /// Seats A (opened by LEAD), B (by A), O (by GONE, a seat no longer open), D (no opener).
    static let seats: [String: VmuxTeamSeat] = {
        var all: [String: VmuxTeamSeat] = [:]
        for (name, parent) in [("A", "LEAD"), ("B", "A"), ("O", "GONE"), ("D", "-")] {
            var seat = VmuxTeamSeat(seat: name, workspaceID: "W", surfaceID: name, surfaceRef: name, stableSurfaceID: "-", role: "-", model: "m", account: "-", session: "-", openedAt: "t")
            seat.parent = parent
            all[name] = seat
        }
        return all
    }()

    @Test("Counter-examples (G3, TEAM-REVIEW 8): a grandparent, the seat itself or an unproven caller does not close; the opener does, the lead once the opener is gone")
    func onlyTheOpenerCloses() {
        let closer = { (caller: String?, proven: Bool, seat: String) in
            VmuxTeamSeats.closerRefusal(caller: caller, proven: proven, seat: seat, seats: Self.seats, lead: "LEAD")
        }
        #expect(closer("LEAD", true, "B") == "B was opened by A, not by LEAD: only A's pane closes it, or LEAD's once A is closed")
        #expect(closer("B", true, "B")?.hasPrefix("B was opened by A, not by B") == true)
        // Unit 8 (integrate-3b F3): the refusal also says that leads are agent panes.
        #expect(closer("A", false, "B") == "TEAM_SEAT=A is not proven: this command does not run in a pane registered to A or titled A"
            + ". Leads and seats are agent panes (Claude, Codex or agy): run it from the agent in A's pane, not from a bare shell")
        #expect(closer("A", true, "B") == nil)
        #expect(closer("LEAD", true, "O") == nil, "the opener GONE is no longer open: the lead closes its seats")
        #expect(closer("A", true, "O")?.hasPrefix("O was opened by GONE, not by A") == true)
        #expect(closer(nil, false, "B") == nil, "the person's own terminal")
        #expect(closer("A", true, "D") == nil, "no opener recorded")
    }

    @Test("Counter-examples (G3): no hand-off, a stale one, an open unit or undelivered mail refuse; HANDOFF.md and HANDOVER.md both count")
    func closeGuard() throws {
        let lines = [Self.spec, Self.start]
        let ledger = VmuxLedger.replay(lines, lead: "LEAD")
        let moved = try #require(VmuxTeamSeats.epoch("2026-12-06T12:01:00Z"))
        let refusal = { (seat: String, handoff: (name: String, size: UInt64, modified: Double)?, mail: ClosedRange<Int>?) in
            VmuxTeamSeats.closeRefusal(seat: seat, lines: lines, ledger: ledger, handoff: handoff, undelivered: mail)
        }
        #expect(refusal("B", nil, nil)?.hasPrefix("B not closed: seats/B/HANDOFF.md is missing or empty (HANDOVER.md counts too)") == true)
        #expect(refusal("B", ("HANDOFF.md", 0, moved + 5), nil)?.contains("is missing or empty") == true)
        #expect(refusal("A", ("HANDOFF.md", 9, moved), nil) == "A not closed: HANDOFF.md is older than its last ledger event (u start at 2026-12-06T12:01:00Z): A writes it again")
        #expect(refusal("A", ("HANDOFF.md", 9, moved + 5), nil) == "A not closed: unit u is open (started, waits on A): clear, land or drop it first")
        #expect(refusal("B", ("HANDOFF.md", 9, moved + 5), 2...3) == "B not closed: mailbox lines 2-3 not delivered yet (deliver them with cmux team deliver B, or mark them read)")
        #expect(refusal("B", ("HANDOFF.md", 9, moved + 5), nil) == nil)
        #expect(refusal("B", ("HANDOVER.md", 9, moved + 5), nil) == nil)
        #expect(VmuxTeamSeats.handoffNames == ["HANDOFF.md", "HANDOVER.md"])
    }
}
