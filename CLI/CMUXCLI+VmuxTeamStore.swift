import CMUXAgentLaunch
import Darwin
import Foundation

// MARK: - `cmux team plan|fsck` (team store, DESIGN.md §1, unit 1)
//
// The store's own verbs, files only (no app socket). `plan` reads, replaces (the lead only) or
// ticks the lead's plan (`plan.md`; each replaced version goes to `plan.log`); `fsck` rebuilds
// `snapshot.json` from both logs' first bytes, the only replay of a whole log. Both take the
// team lock through VmuxTeamFolder.

extension CMUXCLI {
    /// `cmux team plan` prints the plan; `plan set <file>` replaces it (the team's lead only:
    /// its configured lead, else its `lead` row; anyone when it has neither); `plan step <n>`
    /// ticks step n. Prints the new head as `PLAN <head> (step k of n: <step>)`.
    func runVmuxTeamPlan(words: [String], files: VmuxTeamFiles) throws {
        let usage = "plan: usage cmux team plan [set <file> | step <n>]"
        switch words.first {
        case nil:
            guard let text = try? String(contentsOfFile: files.store.plan, encoding: .utf8) else {
                print("no plan in \(files.store.plan): write one with cmux team plan set <file>")
                return
            }
            print(text, terminator: text.hasSuffix("\n") ? "" : "\n")
        case "set":
            guard words.count == 2 else { Self.vmuxTeamRefuse(usage) }
            let path = ((words[1] as NSString).expandingTildeInPath as NSString).standardizingPath
            let file = path.hasPrefix("/") ? path : FileManager.default.currentDirectoryPath + "/" + path
            guard let text = try? String(contentsOfFile: file, encoding: .utf8), VmuxTeamPlanHead.parse(text) != nil else {
                Self.vmuxTeamRefuse("plan set: \(file) is missing, unreadable or empty")
            }
            let lead = files.config.lead ?? files.store.readSnapshot()?.lead?.seat
            if let lead, Self.vmuxTeamClaimedSeat(files) != lead {
                Self.vmuxTeamRefuse("plan set: only the lead \(lead) replaces the plan (this pane is \(Self.vmuxTeamClaimedSeat(files) ?? "no seat")); tick a step with cmux team plan step <n>")
            }
            try files.store.setPlan(text, when: VmuxTeamSeats.stamp())
            print(Self.vmuxTeamPlanLine(files.store.readSnapshot()?.plan))
        case "step":
            guard words.count == 2, let step = Int(words[1]) else { Self.vmuxTeamRefuse(usage) }
            do {
                print(Self.vmuxTeamPlanLine(try files.store.tickPlan(step: step)))
            } catch VmuxTeamFolder.PlanError.noPlan {
                Self.vmuxTeamRefuse("plan step: no plan in \(files.store.plan)")
            } catch VmuxTeamFolder.PlanError.noSuchStep(_, let steps) {
                Self.vmuxTeamRefuse("plan step: no step \(step); the plan has \(steps)")
            }
        default:
            Self.vmuxTeamRefuse(usage)
        }
    }

    /// One line for a plan head: `PLAN <head> (step k of n: <step>)`, or `(every step done)`.
    static func vmuxTeamPlanLine(_ head: VmuxTeamPlanHead?) -> String {
        guard let head else { return "PLAN none" }
        let position = head.step == 0 ? "every step done" : "step \(head.step) of \(head.steps): \(head.current)"
        return "PLAN \(head.head) (\(position))"
    }

    /// `cmux team fsck`: replays both logs from their first bytes under the team lock and
    /// rewrites the snapshot. Prints what it holds and whether the stored one differed. O(logs).
    func runVmuxTeamFsck(files: VmuxTeamFiles) throws {
        let (snapshot, differed) = try files.store.fsck()
        let open = snapshot.units.filter { $0.closed.isEmpty }.count
        let lead = snapshot.lead?.seat ?? files.config.lead ?? "none"
        print("FSCK \(files.folder): \(open) open units, \(snapshot.closed.count + snapshot.units.count - open) closed, \(snapshot.seats.count) seats, lead \(lead); "
            + (differed ? "the stored snapshot differed and was rebuilt" : "the stored snapshot matched"))
    }
}
