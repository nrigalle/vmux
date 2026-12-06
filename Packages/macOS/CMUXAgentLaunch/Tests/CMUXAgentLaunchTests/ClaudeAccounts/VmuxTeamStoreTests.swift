import CMUXAgentLaunch
import Darwin
import Foundation
import Testing

/// Unit 1 of the team design (DESIGN.md §1, §4 row 1): the team store under a scratch root,
/// never the real `~/.vmux`. Each test has a counter-example it must catch: a lost append, a
/// snapshot that drifts from the full replay, a delta read that grows with the log, a team lost
/// when Vmux re-mints runtime ids. CPU only: file and string work.
@Suite("VmuxTeamStore")
struct VmuxTeamStoreTests {
    // MARK: Fixtures

    /// A fresh scratch store root, removed by the caller.
    static func scratchRoot() throws -> String {
        let root = NSTemporaryDirectory() + "vmux-team-store-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        return root
    }

    /// A deterministic generator (SplitMix64), so a failing run is reproducible.
    struct Seeded {
        var state: UInt64

        /// The next 64 random bits.
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }

        /// A number in `0..<bound`.
        mutating func below(_ bound: Int) -> Int { Int(next() % UInt64(bound)) }

        /// One element of a non-empty array.
        mutating func pick<T>(_ items: [T]) -> T { items[below(items.count)] }
    }

    /// The reference the snapshot must equal: the existing full replays of both logs.
    static func reference(_ folder: VmuxTeamFolder, lead: String?) throws -> (ledger: VmuxLedger, seats: [VmuxTeamSeat]) {
        let ledgerText = (try? String(contentsOfFile: folder.ledger, encoding: .utf8)) ?? ""
        let seatsText = (try? String(contentsOfFile: folder.seats, encoding: .utf8)) ?? ""
        let ledger = VmuxLedger.replay(try VmuxLedger.parse(ledgerText), lead: lead)
        let seats = VmuxTeamSeats.open(registry: seatsText).values.sorted { $0.seat < $1.seat }
        return (ledger, seats)
    }

    /// Fails the test with the first difference between the stored snapshot and the replay.
    static func expectSnapshotEqualsReplay(_ folder: VmuxTeamFolder, lead: String?, at step: Int) throws {
        let snapshot = try #require(folder.readSnapshot(), "step \(step): no snapshot")
        let (ledger, seats) = try reference(folder, lead: lead)
        let restored = snapshot.ledger(command: ledger.command)
        #expect(restored.openUnits == ledger.openUnits, "step \(step): open units differ")
        for name in ledger.order {
            let want = try #require(ledger.units[name])
            let got = try #require(restored.units[name], "step \(step): unit \(name) missing")
            #expect(got.closed == want.closed, "step \(step): unit \(name) closed \(got.closed) vs \(want.closed)")
            // A closed unit's open question must survive: the lead's answer is still accepted.
            #expect(got.asked == want.asked, "step \(step): unit \(name) asked '\(got.asked)' vs '\(want.asked)'")
            #expect(restored.phase(got) == ledger.phase(want), "step \(step): unit \(name) phase")
            #expect(restored.waitsOn(got) == ledger.waitsOn(want), "step \(step): unit \(name) waits")
        }
        #expect(restored.readyUnits.map(\.name) == ledger.readyUnits.map(\.name), "step \(step): ready units")
        #expect(snapshot.seats == seats, "step \(step): seats differ")
        let size = { (path: String) in ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.intValue ?? 0 }
        #expect(snapshot.ledgerCover.offset == size(folder.ledger), "step \(step): ledger bytes not all covered")
        #expect(snapshot.seatsCover.offset == size(folder.seats), "step \(step): seats bytes not all covered")
    }

    // MARK: 1. Two writers lose nothing

    @Test("2 writers x 1,000 locked appends: 2,000 whole lines, each once, each judged on every earlier one")
    func twoWritersLoseNothing() throws {
        let root = try Self.scratchRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let folder = VmuxTeamFolder.store(root: root, teamID: "AAAA-0001")
        let perWriter = 1_000
        // Both writers re-spec one shared unit, numbering each line one past the number the
        // snapshot shows: under the lock the numbers run 1...2,000 in file order; a writer that
        // judged on a stale state (the lock's whole purpose) repeats a number.
        let write: @Sendable (String) -> [String] = { writer in
            var failures: [String] = []
            for index in 0..<perWriter {
                do {
                    try folder.update { snapshot in
                        let previous = snapshot.ledger().units["shared"].flatMap { $0.what.split(separator: " ").last.flatMap { Int($0.dropFirst(2)) } } ?? 0
                        let line = VmuxLedgerLine(when: "2026-12-06T12:00:00Z", unit: "shared", seat: writer, event: "spec",
                                                  digest: "-", proof: "-", note: "builder=SB checkers=SC lander=- w=\(writer) i=\(index) n=\(previous + 1)")
                        if let flaw = snapshot.ledger().refusal(line) { throw VmuxTeamFolder.StoreError(description: flaw) }
                        return VmuxTeamFolder.Rows(ledger: [line.row])
                    }
                } catch {
                    failures.append("\(writer) \(index): \(error)")
                }
            }
            return failures
        }
        // Two threads, each opening the lock file itself: flock excludes per open file, so they
        // contend exactly as two processes would.
        let results = Results()
        DispatchQueue.concurrentPerform(iterations: 2) { which in results.add(write(which == 0 ? "WA" : "WB")) }
        let failures = results.all()
        #expect(failures.isEmpty, "\(failures.prefix(3))")
        let text = try String(contentsOfFile: folder.ledger, encoding: .utf8)
        let lines = try VmuxLedger.parse(text)
        #expect(lines.count == 2 * perWriter)
        let field = { (line: VmuxLedgerLine, key: String) in
            line.note.split(separator: " ").first { $0.hasPrefix(key + "=") }.flatMap { Int($0.dropFirst(key.count + 1)) }
        }
        for writer in ["WA", "WB"] {
            let seen = lines.filter { $0.seat == writer }.compactMap { field($0, "i") }
            #expect(Set(seen) == Set(0..<perWriter), "\(writer): \(seen.count) lines, \(Set(seen).count) distinct")
        }
        let numbers = lines.compactMap { field($0, "n") }
        #expect(numbers == Array(1...(2 * perWriter)), "first stale judgement at line \((zip(numbers, 1...).first { $0 != $1 }?.1).map(String.init) ?? "-")")
        #expect(Set(lines.map(\.seat)) == ["WA", "WB"])
        try Self.expectSnapshotEqualsReplay(folder, lead: nil, at: 2 * perWriter)
    }

    // MARK: 2. Snapshot = full replay

    /// The next generated ledger line for a random unit, written by the seat its phase waits on
    /// most of the time (else a random one, so refusals are exercised too).
    static func candidate(_ random: inout Seeded, ledger: VmuxLedger, seats: [String], when: String) -> VmuxLedgerLine {
        // Mostly a unit still moving (open, or closed with a question), sometimes a new one.
        let live = ledger.order.filter { name in ledger.units[name].map { $0.closed.isEmpty || !$0.asked.isEmpty } ?? false }
        let name = live.isEmpty || random.below(6) == 0 ? "u\(ledger.order.count + random.below(3))" : random.pick(live)
        let hashes = ["abcdef1", "1234567", "deadbee"]
        guard let unit = ledger.units[name] else {
            let builder = random.pick(seats)
            let checkers = seats.filter { $0 != builder }.shuffledPrefix(random.below(3), &random)
            let after = random.below(4) == 0 ? " after=u\(random.below(ledger.order.count + 1))" : ""
            let lander = random.below(2) == 0 ? " lander=-" : ""
            return VmuxLedgerLine(when: when, unit: name, seat: random.pick(seats), event: "spec", digest: "-", proof: "-",
                                  note: "builder=\(builder) checkers=\(checkers.isEmpty ? "-" : checkers.joined(separator: ","))\(lander)\(after) work \(name)")
        }
        let event: String
        switch ledger.phase(unit) {
        case "spec": event = random.pick(["start", "start", "staged", "decide", "dropped"])
        case "started", "held": event = random.pick(["staged", "staged", "decide", "dropped"])
        case "staged": event = random.pick(["cleared", "cleared", "held", "staged", "dropped"])
        case "cleared": event = random.pick(["landed", "landed", "decide"])
        case "decide": event = random.pick(["decided", "decided", "dropped"])
        default: event = random.pick(["decided", "spec", "start"])
        }
        // The seat the move is owed by, most of the time; a random seat otherwise.
        let waits = event == "dropped" ? [unit.author] : ledger.waitsOn(unit)
        let actor = random.below(6) == 0 || waits.isEmpty ? random.pick(seats) : random.pick(waits)
        let digest = ["staged", "cleared", "held", "landed"].contains(event) ? (event == "staged" ? random.pick(hashes) : unit.digest) : "-"
        let note = ["decide", "decided", "held", "dropped"].contains(event) ? "because \(random.below(9))" : "-"
        return VmuxLedgerLine(when: when, unit: name, seat: actor, event: event, digest: digest, proof: "-", note: note)
    }

    @Test("Snapshot = full replay at every 100th of 2,000 generated lines, with a foreign writer and a replaced log")
    func snapshotEqualsFullReplay() throws {
        let root = try Self.scratchRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let folder = VmuxTeamFolder.store(root: root, teamID: "BBBB-0002")
        let seats = ["S1", "S2", "S3", "S4", "S5", "LEAD"]
        var random = Seeded(state: 20_261_206)
        var reference = VmuxLedger(lead: nil)
        var written = 0
        var tries = 0
        var kinds: [String: Int] = [:]
        while written < 2_000 {
            tries += 1
            let when = VmuxTeamSeats.stamp(Date(timeIntervalSince1970: 1_796_000_000 + Double(written)))
            var rows = VmuxTeamFolder.Rows()
            if random.below(6) == 0 {
                // A registry row: open or close a seat, with a kind, a parent and a unit.
                var seat = VmuxTeamSeat(seat: random.pick(seats), workspaceID: "W\(random.below(3))", surfaceID: "P\(random.below(9))", surfaceRef: "surface:\(random.below(9))",
                                        stableSurfaceID: "S-\(random.below(9))", role: "-", model: "opus", account: "-", session: "-", openedAt: when)
                seat.parent = random.pick(seats)
                seat.kind = random.pick(["claude", "codex", "agy"])
                seat.unit = seat.seat.lowercased()
                rows.seats = [seat.row(event: random.below(3) == 0 ? "close" : "open", when: when)]
            } else {
                let line = Self.candidate(&random, ledger: reference, seats: seats, when: when)
                guard reference.refusal(line) == nil else { continue }
                _ = reference.apply(line)
                kinds[line.event, default: 0] += 1
                if let unit = reference.units[line.unit], !unit.closed.isEmpty, !unit.asked.isEmpty { kinds["closed with a question", default: 0] += 1 }
                rows.ledger = [line.row]
            }
            written += 1
            if written % 250 == 125 {
                // A foreign writer (the team scripts) appends without touching the snapshot;
                // the next locked append must catch it up.
                let fd = open(rows.seats.isEmpty ? folder.ledger : folder.seats, O_WRONLY | O_APPEND | O_CREAT, 0o644)
                let text = (rows.ledger + rows.seats).joined()
                _ = text.withCString { write(fd, $0, strlen($0)) }
                close(fd)
            } else {
                try folder.update { _ in rows }
            }
            if written % 100 == 0 { try Self.expectSnapshotEqualsReplay(folder, lead: nil, at: written) }
        }
        // Every event kind came up, so the replay was not compared on specs alone.
        for event in VmuxLedger.events + ["closed with a question"] { #expect((kinds[event] ?? 0) > 0, "no \(event) line generated (\(kinds))") }
        // A replaced log (new inode, shorter) is replayed from its first byte.
        let text = try String(contentsOfFile: folder.ledger, encoding: .utf8)
        let kept = text.split(separator: "\n", omittingEmptySubsequences: false).prefix(500).joined(separator: "\n") + "\n"
        try FileManager.default.removeItem(atPath: folder.ledger)
        try kept.write(toFile: folder.ledger, atomically: true, encoding: .utf8)
        try folder.update { _ in VmuxTeamFolder.Rows() }
        try Self.expectSnapshotEqualsReplay(folder, lead: nil, at: -1)
        print("snapshot test: \(written) lines written from \(tries) candidates; events \(kinds.sorted { $0.key < $1.key })")
    }

    // MARK: 3. Delta read is flat

    @Test("A seat's delta read costs its new bytes only: flat at 10^3, 10^4, 10^5 lines")
    func deltaReadIsFlat() throws {
        let root = try Self.scratchRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        var medians: [Int: Double] = [:]
        let fresh = 20
        for exponent in 3...5 {
            let count = Int(pow(10.0, Double(exponent)))
            let folder = VmuxTeamFolder.store(root: root, teamID: "CCCC-000\(exponent)")
            try FileManager.default.createDirectory(atPath: folder.state, withIntermediateDirectories: true)
            var text = ""
            text.reserveCapacity(count * 90)
            for index in 0..<count {
                text += VmuxLedgerLine(when: "2026-12-06T12:00:00Z", unit: "u\(index)", seat: "LEAD", event: "spec", digest: "-", proof: "-", note: "builder=A checkers=- lander=- line \(index)").row
            }
            try text.write(toFile: folder.ledger, atomically: false, encoding: .utf8)
            // The seat's cursor covers all but the last `fresh` lines.
            let all = try #require(text.data(using: .utf8))
            var cut = all.count
            for _ in 0..<fresh { cut = all[..<(cut - 1)].lastIndex(of: UInt8(ascii: "\n")).map { $0 + 1 } ?? 0 }
            let inode = try #require((try FileManager.default.attributesOfItem(atPath: folder.ledger))[.systemFileNumber] as? NSNumber).uint64Value
            try folder.saveCursor(VmuxTeamCursor(ledger: .init(inode: inode, offset: cut), seats: .init()), seat: "S1")
            var times: [Double] = []
            for _ in 0..<15 {
                let start = DispatchTime.now().uptimeNanoseconds
                let delta = try folder.delta(since: folder.readCursor(seat: "S1"))
                times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000)
                // The exact proof of O(new bytes): it read the new lines and nothing else.
                #expect(delta.ledgerLines.count == fresh)
                #expect(delta.bytesRead == all.count - cut)
                #expect(delta.ledgerLines.last?.unit == "u\(count - 1)")
                #expect(delta.cursor.ledger.offset == all.count)
            }
            medians[count] = times.sorted()[times.count / 2]
        }
        let small = try #require(medians[1_000])
        let large = try #require(medians[100_000])
        print("delta read medians (microseconds): \(medians.sorted { $0.key < $1.key })")
        // Timing is the weaker witness (bytesRead above is exact); 100 times the log may not
        // cost more than 5 times the time plus 2 ms of noise.
        #expect(large <= 5 * small + 2_000, "10^5 lines: \(large) us vs 10^3 lines: \(small) us")
    }

    @Test("A partial last line is left for the next read; a replaced file restarts at its first byte")
    func deltaReadEdges() throws {
        let root = try Self.scratchRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let folder = VmuxTeamFolder.store(root: root, teamID: "DDDD-0004")
        try FileManager.default.createDirectory(atPath: folder.state, withIntermediateDirectories: true)
        let one = VmuxLedgerLine(when: "2026-12-06T12:00:00Z", unit: "u1", seat: "LEAD", event: "spec", digest: "-", proof: "-", note: "builder=A checkers=-").row
        try (one + "2026-12-06T12:00:01Z\tu2").write(toFile: folder.ledger, atomically: false, encoding: .utf8)
        let first = try folder.delta(since: VmuxTeamCursor())
        #expect(first.ledgerLines.map(\.unit) == ["u1"])
        #expect(first.cursor.ledger.offset == one.utf8.count)
        try folder.saveCursor(first.cursor, seat: "S1")
        #expect(folder.readCursor(seat: "S1") == first.cursor)
        try FileManager.default.removeItem(atPath: folder.ledger)
        try one.write(toFile: folder.ledger, atomically: true, encoding: .utf8)
        let again = try folder.delta(since: folder.readCursor(seat: "S1"))
        #expect(again.ledgerLines.map(\.unit) == ["u1"], "a new file under the same name is read from its start")
    }

    // MARK: 4. Found again under new runtime ids

    @Test("A team and its seats are found again by stable pane id after Vmux re-mints workspace and pane ids")
    func foundAgainUnderNewRuntimeIDs() throws {
        let root = try Self.scratchRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let leadStable = "5F1E2D3C-0000-4000-8000-00000000AA01"
        // First run: a bare pane (no TEAM_SEAT) of workspace W1 opens a seat.
        let located = try #require(VmuxTeamFolder.locate(folderOption: nil, stableSurfaceID: leadStable, seatFolder: nil, root: root))
        #expect(located.layout == .store)
        #expect(located.id == leadStable)
        let lead = try located.found(caller: nil, stableSurfaceID: leadStable, workspaceID: "W1", surfaceID: "P1", when: "2026-12-06T12:00:00Z")
        #expect(lead == "LEAD")
        var seat = VmuxTeamSeat(seat: "BUILD-9", workspaceID: "W1", surfaceID: "P2", surfaceRef: "surface:2", stableSurfaceID: "5F1E2D3C-0000-4000-8000-00000000AA02",
                                role: "-", model: "opus", account: "-", session: "-", openedAt: "2026-12-06T12:00:05Z")
        seat.parent = lead
        try located.update { _ in VmuxTeamFolder.Rows(seats: [seat.row(event: "open", when: seat.openedAt)]) }
        try located.recordPane(stableSurfaceID: seat.stableSurfaceID, seat: seat.seat, parent: lead)
        // Restart: every runtime id is new (W9, P7, P8); only the stable ids are kept.
        for (stable, name, parent) in [(leadStable, "LEAD", "-"), (seat.stableSurfaceID, "BUILD-9", "LEAD")] {
            let record = try #require(VmuxTeamFolder.paneRecord(root: root, stableSurfaceID: stable.lowercased()), "\(name) not found by its stable id")
            #expect(record.seat == name)
            #expect(record.parent == parent)
            #expect(record.folder == located.folder)
            let again = VmuxTeamFolder.locate(folderOption: nil, stableSurfaceID: stable, seatFolder: nil, root: root)
            #expect(again?.folder == located.folder, "\(name) resolved to \(again?.folder ?? "nothing")")
        }
        let snapshot = try #require(located.readSnapshot())
        #expect(snapshot.lead?.seat == "LEAD")
        #expect(snapshot.lead?.stableSurfaceID == leadStable)
        #expect(snapshot.seats.map(\.seat) == ["BUILD-9"])
        #expect(snapshot.seats.first?.parent == "LEAD")
        // A second founding from the same pane keeps the team and its lead (no second lead row).
        _ = try located.found(caller: nil, stableSurfaceID: leadStable, workspaceID: "W9", surfaceID: "P7", when: "2026-12-06T13:00:00Z")
        let rows = try String(contentsOfFile: located.seats, encoding: .utf8).split(separator: "\n")
        #expect(rows.filter { $0.split(separator: "\t")[2] == "lead" }.count == 1)
    }

    // MARK: Store layout, seat columns, automatic unit, plan

    @Test("Default folder: the store keyed by the caller's stable id; a named folder keeps its state/ layout")
    func defaultFolderAndLayouts() throws {
        let root = "/scratch/teams"
        let fresh = try #require(VmuxTeamFolder.locate(folderOption: nil, stableSurfaceID: "abc-123", seatFolder: nil, root: root))
        #expect(fresh.folder == "/scratch/teams/ABC-123")
        #expect(fresh.ledger == "/scratch/teams/ABC-123/ledger.tsv")
        #expect(fresh.lock == "/scratch/teams/ABC-123/team.lock")
        #expect(fresh.snapshot == "/scratch/teams/ABC-123/snapshot.json")
        #expect(fresh.cursor("S1") == "/scratch/teams/ABC-123/cursor/S1")
        #expect(fresh.seatFolder("S1") == "/scratch/teams/ABC-123/seats/S1")
        let named = VmuxTeamFolder.at("/work/team", root: root)
        #expect(named.layout == .named)
        #expect(named.ledger == "/work/team/state/ledger.tsv")
        #expect(named.seats == "/work/team/state/seats.tsv")
        #expect(named.lock == "/work/team/state/ledger.lock", "the team scripts' own lock, so both exclude each other")
        #expect(VmuxTeamFolder.at("/scratch/teams/ABC-123", root: root).layout == .store)
        // An explicit folder wins; then the seat's exported folder; outside any pane, nothing.
        #expect(VmuxTeamFolder.locate(folderOption: "/work/team", stableSurfaceID: "abc", seatFolder: nil, root: root)?.folder == "/work/team")
        #expect(VmuxTeamFolder.locate(folderOption: nil, stableSurfaceID: nil, seatFolder: "/work/team", root: root)?.folder == "/work/team")
        #expect(VmuxTeamFolder.locate(folderOption: nil, stableSurfaceID: nil, seatFolder: nil, root: root) == nil)
        #expect(VmuxTeamFolder.teamID(stableSurfaceID: "../../etc") == nil)
        #expect(VmuxTeamFolder.teamID(stableSurfaceID: "") == nil)
    }

    @Test("A new team folder and its root are spelled one way, with or without /private, before and after it exists")
    func oneSpellingForPaths() throws {
        let root = try Self.scratchRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        // NSTemporaryDirectory lives under /var, a link to /private/var: both spellings name it.
        let spelled = root.hasPrefix("/private/") ? root : "/private" + root
        try #require(FileManager.default.fileExists(atPath: spelled))
        let fresh = VmuxTeamFolder.at(spelled + "/NEW-1", root: root)
        #expect(fresh.layout == .store, "a store folder about to be made was read as a named one: \(fresh.folder)")
        #expect(fresh.folder == VmuxTeamFolder.store(root: root, teamID: "NEW-1").folder)
        #expect(fresh.folder == VmuxTeamFolder.store(root: spelled, teamID: "NEW-1").folder)
        try FileManager.default.createDirectory(atPath: fresh.folder, withIntermediateDirectories: true)
        #expect(VmuxTeamFolder.at(spelled + "/NEW-1", root: root).folder == fresh.folder, "the spelling changed once the folder existed")
        #expect(VmuxTeamFolder.standardRoot(environment: ["VMUX_TEAMS_DIR": spelled]) == VmuxTeamFolder.standardRoot(environment: ["VMUX_TEAMS_DIR": root]))
    }

    @Test("The disk floor reads a new team's folder before it exists (live check: every first open was refused)")
    func freeDiskOfAFolderNotMadeYet() throws {
        let root = try Self.scratchRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let unborn = VmuxTeamFolder.store(root: root + "/teams", teamID: "ABCD-0001").folder
        #expect(!FileManager.default.fileExists(atPath: unborn))
        let free = try #require(VmuxTeamLaunch.freeDiskGiB(at: unborn), "no reading for \(unborn)")
        let here = try #require(VmuxTeamLaunch.freeDiskGiB(at: root))
        #expect(abs(free - here) < 1, "the reading is the disk the folder will live on")
    }

    @Test("Seats keep kind, parent and unit; a 12-column row of round 2 still reads")
    func seatColumns() {
        var seat = VmuxTeamSeat(seat: "X", workspaceID: "W", surfaceID: "P", surfaceRef: "surface:1", stableSurfaceID: "S", role: "-", model: "opus", account: "a1", session: "s", openedAt: "2026-12-06T12:00:00Z")
        seat.parent = "LEAD"
        seat.kind = "codex"
        seat.unit = "x"
        let row = seat.row(event: "open", when: seat.openedAt)
        #expect(row.split(separator: "\t").count == 14)
        #expect(VmuxTeamSeats.open(registry: row)["X"] == seat)
        let old = "2026-12-06T12:00:00Z\tY\topen\tW\tP\tsurface:2\tS2\t-\topus\ta1\ts\tLEAD\n"
        let read = VmuxTeamSeats.open(registry: old)["Y"]
        #expect(read?.kind == "claude")
        #expect(read?.unit == "-")
        #expect(read?.parent == "LEAD")
        #expect(VmuxTeamSeats.open(registry: old + "2026-12-06T12:00:00Z\tLEAD\tlead\tW\tP\tsurface:0\tS0\tlead\t-\t-\t-\t-\tclaude\t-\n").count == 1, "a lead row is not a seat")
    }

    @Test("open adds one unit per seat, named after it: builder the seat, checker the caller, no lander")
    func automaticUnit() throws {
        let ledger = VmuxLedger(lead: nil)
        let line = try #require(VmuxTeamFolder.automaticUnit(seat: "BUILD-9", caller: "LEAD", task: "Build the store: builder=X max=3\tnow", when: "2026-12-06T12:00:00Z", ledger: ledger).line)
        #expect(line.unit == "build-9")
        #expect(line.seat == "LEAD")
        #expect(line.event == "spec")
        #expect(line.note == "builder=BUILD-9 checkers=LEAD lander=- Build the store: builder:X max:3 now")
        var opened = ledger
        _ = opened.apply(line)
        #expect(opened.waitsOn(try #require(opened.units["build-9"])) == ["BUILD-9"])
        // A unit of that name already exists: the seat keeps it.
        #expect(VmuxTeamFolder.automaticUnit(seat: "BUILD-9", caller: "LEAD", task: "", when: "2026-12-06T12:01:00Z", ledger: opened).line == nil)
        // A caller that is the seat itself cannot check it: no unit, and why.
        let refused = VmuxTeamFolder.automaticUnit(seat: "BUILD-9", caller: "BUILD-9", task: "", when: "2026-12-06T12:00:00Z", ledger: ledger)
        #expect(refused.line == nil)
        #expect(refused.why?.contains("cannot check its own unit") == true)
        // The task is the brief's first words, at most 60 characters.
        #expect(VmuxTeamFolder.task(fromBrief: "\n# BUILD-1: team store, unit 1 of DESIGN.md §4 (Claude Opus 5.5, builder) and more words here\nrest") == "BUILD-1: team store, unit 1 of DESIGN.md §4 (Claude Opus 5.5")
    }

    @Test("The plan: head, current step, a replaced version kept in plan.log, a step ticked")
    func planFiles() throws {
        let root = try Self.scratchRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let folder = VmuxTeamFolder.store(root: root, teamID: "EEEE-0005")
        try folder.setPlan("Ship the store\n- [x] design\n- [ ] build\n- [ ] check\n", when: "2026-12-06T12:00:00Z")
        #expect(folder.readSnapshot()?.plan == VmuxTeamPlanHead(head: "Ship the store", step: 2, steps: 3, current: "build"))
        try folder.setPlan("Ship the store v2\n- [ ] build\n", when: "2026-12-06T12:05:00Z")
        let log = try String(contentsOfFile: folder.planLog, encoding: .utf8)
        #expect(log.contains("Ship the store\n- [x] design"), "the replaced version is kept")
        #expect(try folder.tickPlan(step: 1) == VmuxTeamPlanHead(head: "Ship the store v2", step: 0, steps: 1, current: ""))
        #expect(try String(contentsOfFile: folder.plan, encoding: .utf8) == "Ship the store v2\n- [x] build\n")
        #expect(throws: VmuxTeamFolder.PlanError.self) { try folder.tickPlan(step: 4) }
    }
}

/// Failure lines gathered from concurrent writers.
final class Results: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    /// Adds one writer's failures.
    func add(_ found: [String]) {
        lock.lock()
        lines += found
        lock.unlock()
    }

    /// Every failure so far.
    func all() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return lines
    }
}

extension Array {
    /// The first `count` elements of a seeded shuffle (Fisher-Yates over a copy).
    func shuffledPrefix(_ count: Int, _ random: inout VmuxTeamStoreTests.Seeded) -> [Element] {
        var copy = self
        for index in stride(from: copy.count - 1, to: 0, by: -1) { copy.swapAt(index, random.below(index + 1)) }
        return Array(copy.prefix(count))
    }
}
