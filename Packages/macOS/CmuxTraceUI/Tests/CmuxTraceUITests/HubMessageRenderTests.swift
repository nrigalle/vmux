import CmuxTrace
import Foundation
import SwiftUI
import Testing
@testable import CmuxTraceUI

/// Draws the messages of a conversation as the owner reads them, for a look before and after a
/// change of the bubbles: long plans written in full, paragraphs and lists, paths and commands,
/// short replies. Files are named `messages-<what>-<width>-<appearance>.png`.
@MainActor
@Suite("Hub message renders")
struct HubMessageRenderTests {
    /// A long message typed as one paragraph.
    static let plan = """
    Do not run the whole suite yet. First collect the few slow cases from the last run, and keep that collection under twenty minutes. Save each slow case so you can replay it quickly and see whether the cache settings or the parser is at fault. If the cache settings are wrong for a case, try another setting before you touch the parser itself, and tell me what you found before you change anything else.
    """

    /// What an agent writes: paragraphs, a list, paths, a command and a code block.
    static let agentReport = """
    Collected 7 systems where GMRES needs more than 400 iterations. They are saved in `runs/2026-10-06/systems/`, one `.npz` per system.

    What I see so far:
    - 5 of 7 come from the boundary layer mesh, with an aspect ratio above 1e4.
    - ILU(0) stalls on all of them; AMG converges on 4.
    - The 2 others are singular: the pressure is not pinned.

    To reproduce one:
    ```
    python tools/replay.py runs/2026-10-06/systems/sys_03.npz --precond amg
    ```
    Next: try AMG with a smoother suited to anisotropy, then report before touching the solver.
    """

    private func write(_ view: some View, _ name: String, width: CGFloat, height: CGFloat) throws {
        for scheme in [ColorScheme.dark, .light] {
            try ViewRenderer.write(
                view.background(Color.traceSurface),
                named: "messages-\(name)-\(Int(width))-\(scheme == .dark ? "dark" : "light")",
                size: CGSize(width: width, height: height),
                scheme: scheme
            )
        }
    }

    private func conversation(_ team: HubMockupTeam, _ conversation: SessionLinkConversation) -> some View {
        HubConversationView(
            link: team.link, summary: team.summary(of: conversation), posts: team.posts(of: conversation), waits: [:],
            attention: LinkAttentionArea(link: team.link, waits: [:], storageError: nil, focusTerminal: { _ in }, update: { _ in }),
            sendError: nil, draft: .constant(""), back: {}, send: { _ in }, focusTerminal: { _ in }
        )
    }

    @Test func aLongPlanOfThePersonAndAnAgentsReportInFull() throws {
        var team = HubMockupTeam()
        let line = SessionLinkConversation(agents: [team.backend])
        team.post(from: nil, to: [team.backend], Self.plan, at: team.time(11, 8))
        team.post(from: team.backend, to: [SessionLink.ownerID], Self.agentReport, at: team.time(11, 31))
        team.post(from: nil, to: [team.backend], "Good. Go on with AMG.", at: team.time(11, 33))
        team.post(from: team.backend, to: [SessionLink.ownerID], "On it.", at: team.time(11, 33).addingTimeInterval(20))
        for width in [CGFloat(420), 360] {
            try write(conversation(team, line), "plan", width: width, height: 1_400)
        }
    }

    /// The field the person writes in: empty, with three lines, and with more than it shows.
    @Test func theMessageFieldEmptyGrowingAndFull() throws {
        let texts = ["", "First line\nSecond line\nThird line, a little longer than the others", (1...12).map { "Line \($0) of a long message" }.joined(separator: "\n")]
        let stack = VStack(spacing: 24) {
            ForEach(Array(texts.enumerated()), id: \.offset) { _, text in
                HubComposer(audience: "Claude Lead", draft: .constant(text), refusal: nil, send: {})
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        try write(stack, "field", width: 420, height: 420)
    }

    @Test func messagesBetweenAgentsWithTheirNamesAndReceipts() throws {
        var team = HubMockupTeam()
        team.post(from: team.backend, to: [team.frontend, team.tests], "Export endpoint is on branch export-api. GET /exports/{id}.csv streams the rows. 14 tests pass (pytest tests/export).", at: team.time(14, 12))
        team.post(from: team.backend, to: [team.frontend, team.tests], "Open point: the column order. Frontend decides.", at: team.time(14, 12).addingTimeInterval(20))
        team.post(from: nil, to: [team.backend, team.frontend, team.tests], "Use ISO 8601 with the offset everywhere.\n\nAnd keep `exports_flag` off on main until Review signs.", at: team.time(14, 26))
        team.post(from: team.frontend, to: [team.backend, team.tests], "Ok", at: team.time(14, 27))
        try write(conversation(team, team.group), "group", width: 420, height: 900)
    }
}
