import CMUXAgentLaunch
import Foundation

// MARK: - `cmux team status` (DESIGN.md §1 sidebar panel, §4 unit 7)
// Placeholder written by unit 1 (team store) so this unit never edits a shared file: the
// dispatch line in CMUXCLI+VmuxTeamCommands.swift and the project entry already point here.

extension CMUXCLI {
    /// `cmux team status [--since] [--json] [--md]`: the board. Until unit 7 fills it, the
    /// install A status of the caller's workspace team, as before.
    func runVmuxTeamStatus(words: [String], args: [String]) {
        let env = ProcessInfo.processInfo.environment
        // A team of the store (opened by `cmux team open`, or attached): the app's board.
        if let team = Self.vmuxTeamStatusStoreTeam(args: args, environment: env) {
            print(Self.vmuxTeamBoardText(team))
            return
        }
        print(vmuxTeamStatusText(environment: env, teams: VmuxTeamStore.standard()))
    }

    /// The store team `status` shows: the attached team of `--config`, else the team of this
    /// pane's record (CMUX_STABLE_SURFACE_ID); nil when neither names one.
    static func vmuxTeamStatusStoreTeam(args: [String], environment env: [String: String]) -> VmuxTeamFolder? {
        let root = VmuxTeamFolder.standardRoot(environment: env)
        if let path = vmuxTeamOptionValue(args, name: "--config"), let folder = (try? VmuxTeamConfig(contentsOf: (path as NSString).expandingTildeInPath))?.folder {
            let team = VmuxTeamFolder.at(folder, root: root)
            return team.layout == .attached ? team : nil
        }
        guard let stable = env["CMUX_STABLE_SURFACE_ID"], let record = VmuxTeamFolder.paneRecord(root: root, stableSurfaceID: stable) else { return nil }
        return VmuxTeamFolder.at(record.folder, root: root)
    }

    /// The board as text: one head line, then one line per seat from the app's board.json
    /// (`SEAT state since why`), and the plan line.
    static func vmuxTeamBoardText(_ team: VmuxTeamFolder) -> String {
        let lead = team.attachment?.lead ?? team.ledgerLead ?? "?"
        var lines = ["team \(team.folder) (\(team.layout.rawValue)), lead \(lead), store \(team.state)"]
        if let data = FileManager.default.contents(atPath: team.state + "/board.json"),
           let board = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            lines.append("board of \(board["updatedAt"] as? String ?? "?")")
            for seat in board["seats"] as? [[String: Any]] ?? [] {
                let unit = (seat["unit"] as? String).map { " unit \($0)" } ?? ""
                lines.append("- \(seat["seat"] as? String ?? "?") \(seat["state"] as? String ?? "?") since \(seat["since"] as? String ?? "?")\(unit): \(seat["why"] as? String ?? "")")
            }
        } else {
            lines.append("no board yet: the running Vmux writes board.json within a few seconds of seeing this team's panes")
        }
        lines.append(VmuxTeamHook.planLine(plan: (try? String(contentsOfFile: team.plan, encoding: .utf8)).flatMap(VmuxTeamPlanHead.parse), needsYou: 0))
        return lines.joined(separator: "\n")
    }
}
