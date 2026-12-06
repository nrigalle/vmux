import CMUXAgentLaunch
import Darwin
import Foundation

// MARK: - `cmux team report|floors` (DESIGN.md §3 G1-G2, §4 unit 3: gates)
//
// `report` is the helper protocol's DONE step: it stages the caller's unit with its REPORT.md
// as proof, through the same locked append and gate G1 as `cmux team ledger <unit> staged`.
// `floors` is the CARE step: the disk and memory floors of gate G2, read and judged as `open`
// judges them, so a build or a long run starts only when a new seat could.

extension CMUXCLI {
    /// `cmux team report [UNIT]`: stages the caller's unit with `seats/<SEAT>/REPORT.md` as its
    /// proof and that file's sha256 as the staged hash (gate G1: refused without a REPORT.md
    /// written since the unit's start, nothing written), then tells its checkers like any
    /// ledger event. The unit: the one named, else the seat's own unit from its open, else its
    /// only open unit. O(ledger lines) to pick the unit, O(report bytes) for the hash.
    func runVmuxTeamReport(words: [String], args: [String], files: VmuxTeamFiles, client: SocketClient) throws {
        guard let seat = Self.vmuxTeamClaimedSeat(files), VmuxLedger.isSeatName(seat) else {
            Self.vmuxTeamRefuse("report: TEAM_SEAT is unset and this pane is no seat of the team; run it from a seat's pane")
        }
        let proof = "seats/\(seat)/REPORT.md"
        let path = files.folder + "/" + proof
        let size = ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.uint64Value ?? 0
        guard size > 0, let digest = Self.vmuxTeamSHA256(atPath: path) else {
            Self.vmuxTeamRefuse("report: write \(path) first: one line per fact with its proof, under PROVED, HYPOTHESIS, UNKNOWN")
        }
        let (_, ledger) = try Self.vmuxTeamLedger(files)
        let own = Self.vmuxTeamSeats(files)[seat]?.unit
        let unit = words.first ?? Self.vmuxTeamReportUnit(seat: seat, own: own, ledger: ledger)
        let line = VmuxLedgerLine(when: VmuxTeamSeats.stamp(), unit: unit, seat: seat, event: "staged", digest: digest, proof: proof, note: "report")
        try vmuxTeamRecordAndTell(line, files: files, client: client)
    }

    /// The unit `report` stages when none is named: the seat's own unit from its open when it
    /// still builds it, else its only open unit; refused, naming them, when it has none or
    /// several.
    static func vmuxTeamReportUnit(seat: String, own: String?, ledger: VmuxLedger) -> String {
        let building = ledger.openUnits.filter { $0.builder == seat }.map(\.name)
        if let own, building.contains(own) { return own }
        if building.count == 1, let only = building.first { return only }
        let listed = building.isEmpty ? "it builds no open unit" : "it builds \(building.joined(separator: ", "))"
        vmuxTeamRefuse("report: name the unit, cmux team report <unit> (\(listed))")
    }

    /// `cmux team floors`: whether a build or a new seat may start now (gate G2's disk and
    /// memory floors, as `open` judges them). `FLOORS pass` with the readings and floors, exit
    /// 0; else the refusal, exit 2. Reads the disk twice and `memory_pressure` once.
    func runVmuxTeamFloors(args: [String], files: VmuxTeamFiles) throws {
        let now = Self.vmuxTeamFloorReadings(files: files)
        let floors = (disk: files.config.diskFloorGiB, memory: files.config.memoryFloor)
        if let why = VmuxTeamLaunch.openRefusal(liveFree: now.live, trend: now.trend, memoryFloor: floors.memory, freeDiskGiB: now.disk, diskFloorGiB: floors.disk) {
            Self.vmuxTeamRefuse("floors: \(why)")
        }
        let trend = now.trend.flatMap { $0.min().map { lowest in ", lowest of the last \(now.trend?.count ?? 0) readings \(lowest) %" } } ?? ""
        let disk = String(format: "%.1f GiB free (floor %.0f GiB)", now.disk ?? 0, floors.disk)
        print("FLOORS pass: disk \(disk); memory \(now.live ?? 0) % free now\(trend) (floor \(floors.memory) %)")
    }
}
