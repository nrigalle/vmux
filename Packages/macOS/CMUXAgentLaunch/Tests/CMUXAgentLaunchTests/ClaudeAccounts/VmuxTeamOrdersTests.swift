import CMUXAgentLaunch
import Darwin
import Foundation
import Testing

/// Team orders (DESIGN.md §4 row 2): who may send an order (from the team's pane records), the
/// nudge rule (typed once a batch, never over a draft or a dialog, at most two Enter presses)
/// and the exports. Each rule next to the case that must pass, so a rule that refuses or allows
/// everything fails. Files in a temporary store only; CPU, well under a second.
@Suite("VmuxTeamOrders")
struct VmuxTeamOrdersTests {
    static let leadPane = "11111111-AAAA-4AAA-8AAA-AAAAAAAAAAAA"
    static let helperPane = "22222222-BBBB-4BBB-8BBB-BBBBBBBBBBBB"
    static let subPane = "33333333-CCCC-4CCC-8CCC-CCCCCCCCCCCC"
    static let siblingPane = "44444444-DDDD-4DDD-8DDD-DDDDDDDDDDDD"
    static let otherTeamPane = "55555555-EEEE-4EEE-8EEE-EEEEEEEEEEEE"

    /// A store with one team: LEAD (lead pane), HELPER opened by LEAD, SUB opened by HELPER,
    /// SIBLING opened by LEAD; and a second team led by another pane.
    static func team() throws -> (root: String, folder: VmuxTeamFolder) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vteam-orders-\(UUID().uuidString)").path
        let folder = VmuxTeamFolder.store(root: root, teamID: leadPane)
        let lead = try folder.found(caller: nil, stableSurfaceID: leadPane, workspaceID: "W", surfaceID: "R1", when: "2026-12-06T22:00:00Z")
        try folder.recordPane(stableSurfaceID: helperPane, seat: "HELPER", parent: lead)
        try folder.recordPane(stableSurfaceID: subPane, seat: "SUB", parent: "HELPER")
        try folder.recordPane(stableSurfaceID: siblingPane, seat: "SIBLING", parent: lead)
        let other = VmuxTeamFolder.store(root: root, teamID: otherTeamPane)
        _ = try other.found(caller: nil, stableSurfaceID: otherTeamPane, workspaceID: "W", surfaceID: "R9", when: "2026-12-06T22:00:00Z")
        return (root, folder)
    }

    // MARK: Order check

    @Test("An order passes from the recipient's parent or the team's lead, and from nobody else")
    func orderCheck() throws {
        let (root, folder) = try Self.team()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let decide = { (sender: String?, recipient: String?) in VmuxTeamOrderCheck.decide(senderStableID: sender, recipientStableID: recipient, root: root) }
        #expect(decide(Self.leadPane, Self.helperPane) == .checked(sender: "LEAD"))
        #expect(decide(Self.helperPane, Self.subPane) == .checked(sender: "HELPER"))
        // The lead may order a grandchild; ids compare in any case.
        #expect(decide(Self.leadPane.lowercased(), Self.subPane) == .checked(sender: "LEAD"))
        // Counter-examples: a sibling, a child ordering its parent, another team, no pane, a
        // pane in no team, the recipient itself.
        #expect(decide(Self.siblingPane, Self.helperPane) == .unchecked("the sender (SIBLING) is neither HELPER's parent (LEAD) nor the team's lead"))
        #expect(decide(Self.subPane, Self.helperPane) == .unchecked("the sender (SUB) is neither HELPER's parent (LEAD) nor the team's lead"))
        #expect(decide(Self.otherTeamPane, Self.helperPane) == .unchecked("the sender's pane is not in the recipient's team"))
        #expect(decide(nil, Self.helperPane) == .unchecked("no process above the sending command names a Vmux pane"))
        #expect(decide(Self.leadPane, "66666666-FFFF-4FFF-8FFF-FFFFFFFFFFFF") == .unchecked("the recipient's pane is in no team"))
        #expect(decide(Self.helperPane, Self.helperPane) == .unchecked("the sender is the recipient"))
        #expect(VmuxTeamOrderCheck.root(forTeamFolder: folder.folder, fallbackRoot: "/elsewhere") == VmuxTeamFolder.canonical(root))
        #expect(VmuxTeamOrderCheck.root(forTeamFolder: "/no/such/team", fallbackRoot: "/elsewhere") == "/elsewhere")
        #expect(VmuxTeamOrderCheck.root(forTeamFolder: nil, fallbackRoot: "/elsewhere") == "/elsewhere")
    }

    // MARK: Nudge

    @Test("The nudge is typed once a batch, never over a draft or a dialog, and only when something waits")
    func nudgeOncePerBatch() {
        #expect(VmuxTeamNudge.decide(queued: [], lastNudged: nil, box: "empty") == .nothingQueued)
        #expect(VmuxTeamNudge.decide(queued: ["m1"], lastNudged: nil, box: "empty") == .type)
        #expect(VmuxTeamNudge.decide(queued: ["m1"], lastNudged: nil, box: nil) == .type)
        // The same batch again: typed once.
        #expect(VmuxTeamNudge.decide(queued: ["m1"], lastNudged: "m1", box: "empty") == .alreadyNudged("m1"))
        // A newer message makes a new batch.
        #expect(VmuxTeamNudge.decide(queued: ["m1", "m2"], lastNudged: "m1", box: "empty") == .type)
        // A person's draft or an open dialog: nothing typed, whatever waits.
        #expect(VmuxTeamNudge.decide(queued: ["m1"], lastNudged: nil, box: "draft") == .held("draft"))
        #expect(VmuxTeamNudge.decide(queued: ["m1", "m2"], lastNudged: "m1", box: "dialog") == .held("dialog"))
    }

    @Test("A second Enter only when the box still holds exactly the line, and never a third")
    func nudgePresses() {
        let line = VmuxTeamNudge.line
        #expect(VmuxTeamNudge.pressAgain(presses: 1, box: "draft", draftLength: line.count, typed: line, promptShowsLine: true))
        #expect(!VmuxTeamNudge.pressAgain(presses: 2, box: "draft", draftLength: line.count, typed: line, promptShowsLine: true))
        #expect(!VmuxTeamNudge.pressAgain(presses: 1, box: "empty", draftLength: nil, typed: line, promptShowsLine: false))
        // Someone typed after the line: more text than the line is a draft, never pressed.
        #expect(!VmuxTeamNudge.pressAgain(presses: 1, box: "draft", draftLength: line.count + 4, typed: line, promptShowsLine: true))
        #expect(!VmuxTeamNudge.pressAgain(presses: 1, box: "draft", draftLength: line.count, typed: line, promptShowsLine: false))
        #expect(VmuxTeamNudge.maximumPresses == 2)
        #expect(VmuxTeamNudge.line(ordersFile: nil) == "vmux: read your orders")
        #expect(VmuxTeamNudge.line(ordersFile: "/t/seats/A/ORDERS.md") == "vmux: read your orders in /t/seats/A/ORDERS.md")
        #expect(VmuxTeamNudge.wakeableKinds == ["claude"] && VmuxTeamNudge.drainingKinds == ["claude", "codex", "agy"])
        // Only a known kind no hook wakes is nudged; the lead row's `-` never is.
        #expect(VmuxTeamNudge.needsNudge(kind: "codex") && VmuxTeamNudge.needsNudge(kind: "agy"))
        #expect(!VmuxTeamNudge.needsNudge(kind: "claude") && !VmuxTeamNudge.needsNudge(kind: "-"))
    }

    // MARK: Exports

    @Test("Exports: one mailbox line in the scripts' format, the whole body in ORDERS.md")
    func exports() {
        #expect(VmuxTeamExport.mailboxLine(time: "22:10:00Z", sender: "LEAD", body: "do step 2\n\n  then report ") == "22:10:00Z from LEAD | do step 2 / then report | -\n")
        #expect(VmuxTeamExport.mailboxLine(time: "22:10:00Z", sender: "A", body: "LEDGER u staged", proof: "seats/A/REPORT.md") == "22:10:00Z from A | LEDGER u staged | seats/A/REPORT.md\n")
        #expect(VmuxTeamExport.ordersEntry(stamp: "2026-12-06T22:10:00Z", kind: "order", sender: "LEAD", id: "abc", body: "line 1\nline 2") == "## 2026-12-06T22:10:00Z order from LEAD (message abc)\nline 1\nline 2\n\n")
    }

    // MARK: Process chain

    @Test("The app proves the stable pane id with the same process that proves the pane")
    func provenStableID() {
        typealias Link = (ancestor: VmuxTeamCallerProof.Ancestor, stable: String?)
        let chain: [Link] = [
            (.init(pid: 40, surface: "FORGED", terminal: nil), "FORGED-STABLE"),
            (.init(pid: 30, surface: nil, terminal: "ttys001"), nil),
            (.init(pid: 20, surface: "AGENT", terminal: "ttys001"), "AGENT-STABLE"),
            (.init(pid: 10, surface: nil, terminal: nil), nil),
        ]
        // The topmost process under the app decides, not one started below it.
        #expect(VmuxTeamCallerProof.provenStableID(chain, app: 10) == "AGENT-STABLE")
        // A chain that does not reach the app proves nothing.
        #expect(VmuxTeamCallerProof.provenStableID(chain, app: 99) == nil)
        #expect(VmuxTeamCallerProof.provenStableID(chain, app: nil) == nil)
        // This test's own chain reads without failing and ends at launchd or before.
        let own = VmuxTeamCallerProof.ancestors(from: getpid(), app: nil)
        #expect(own.first?.ancestor.pid == getpid())
        #expect(VmuxTeamCallerProof.parent(of: getpid()) == getppid())
    }
}
