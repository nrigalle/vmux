import CmuxTrace
import Foundation
import SwiftUI
import Testing
@testable import CmuxTraceUI

/// Draws the VAS of 6 Oct (the owner at 12:07 and 12:11, the second lead's amendments of 12:20) to
/// PNG files for a look at the design, when `TRACE_RENDER_DIR` names a folder; otherwise these do
/// nothing: a VAS just started, his team with a technical lead and two workers, a hire awaiting
/// the leads' agreement, every live state with the warnings, and the start window in its states.
/// Files are named `vas-<what>-<appearance>.png`.
@MainActor
@Suite("VAS renders")
struct HubVASRenderTests {
    private func write(_ view: some View, _ name: String, size: CGSize, ground: Color = .traceCanvas) throws {
        for scheme in [ColorScheme.dark, .light] {
            try ViewRenderer.write(view.background(ground), named: "vas-\(name)-\(scheme == .dark ? "dark" : "light")", size: size, scheme: scheme)
        }
    }

    /// The Details page of a team, with what the app says live of each member.
    private func page(
        _ link: SessionLink, activity: [UUID: HubMemberActivity] = [:], waits: [UUID: SessionLinkWait] = [:]
    ) -> some View {
        let models = Dictionary(link.members.map { ($0.panelID, $0.model ?? ($0.provider == .codex ? "gpt-6.1-sol" : "claude-opus-5-5")) }, uniquingKeysWith: { first, _ in first })
        let details = HubDetailsTeam(link: link, waits: waits, activity: { activity[$0] }) { models[$0.panelID] }
        return HubDetailsContent(
            title: "Lotus",
            subtitle: HubDetailsHeading.subtitle(memberCount: link.currentMembers.count, startedAt: link.createdAt, now: link.createdAt, format: HubDetailsFixtures.format),
            link: link, waits: waits, team: details, back: {},
            actions: { _ in HubDetailsRowActions(openTerminal: {}) }
        )
    }

    /// The hub's members of everyone in the team, with the same live states.
    private func members(_ link: SessionLink, activity: [UUID: HubMemberActivity]) -> some View {
        let everyone = SessionLinkConversation(agents: Set(link.currentMembers.map(\.panelID)))
        return HubMembersView(link: link, members: HubHome.members(of: everyone, in: link), waits: [:], back: {}, focusTerminal: { _ in })
            .environment(\.hubLive, HubLive(activity: { activity[$0] }))
    }

    // MARK: The team

    @Test func aVASJustStarted() throws {
        let (link, ceo, cto) = HubVASTests.justStarted()
        let activity: [UUID: HubMemberActivity] = [:]
        // The CTO's first task was typed twenty seconds ago; its turn has not started yet.
        try write(page(link, activity: activity), "started-details", size: CGSize(width: 1_000, height: 460))
        try write(members(link, activity: activity), "started-members", size: CGSize(width: 420, height: 260), ground: .traceSurface)
    }

    @Test func hisTeamWithATechnicalLeadAndTwoWorkers() throws {
        let (link, ceo, cto, lead, workers) = HubVASTests.withTechnicalLead()
        let now = Date()
        let activity: [UUID: HubMemberActivity] = [
            workers[0]: .stopped(since: now.addingTimeInterval(-7 * 60)), 
        ]
        try write(page(link, activity: activity), "team-details", size: CGSize(width: 1_000, height: 560))
        try write(members(link, activity: activity), "team-members", size: CGSize(width: 420, height: 520), ground: .traceSurface)
    }

    /// Every state the app can say of a member, one per member, and the warnings it raised.

    // MARK: The start window

    @Test func theWindowThatStartsAVASInItsStates() throws {
        func sheet(_ draft: TeamStartDraft = TeamStartDraft(), isStarting: Bool = false, refusal: String? = nil) -> TeamStartSheet {
            TeamStartSheet(workspaceName: "Lotus", start: { _, _, _ in nil }, cancel: {}, draft: draft, isStarting: isStarting, refusal: refusal)
        }
        let size = CGSize(width: 560, height: 500)
        try write(sheet(), "start-empty", size: size, ground: .traceSurface)
        var filled = TeamStartDraft()
        filled.brief = "Debug the Lotus layout export: the exported PDF loses its last column on A4. Find why, fix it, and add a test that would have caught it."
        try write(sheet(filled), "start-filled", size: size, ground: .traceSurface)
        try write(sheet(filled, isStarting: true), "start-starting", size: size, ground: .traceSurface)
        var askFirst = filled
        askFirst.hires = .askFirst
        try write(sheet(askFirst, refusal: "The CEO could not be started: Codex is not installed. The CTO was not started either."), "start-failed", size: size, ground: .traceSurface)
    }
}
