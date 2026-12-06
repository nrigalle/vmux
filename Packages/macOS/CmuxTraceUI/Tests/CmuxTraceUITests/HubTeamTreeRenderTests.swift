import CmuxTrace
import Foundation
import SwiftUI
import Testing
@testable import CmuxTraceUI

/// Draws the team in its three levels, as asked on 6 Oct 11:55: a first team, and a
/// fuller one with managers. Files are named `levels-<what>-<appearance>.png`.
@MainActor
@Suite("Hub level renders")
struct HubTeamTreeRenderTests {
    private func write(_ view: some View, _ name: String, size: CGSize, ground: Color = .traceCanvas) throws {
        for scheme in [ColorScheme.dark, .light] {
            try ViewRenderer.write(view.background(ground), named: "levels-\(name)-\(scheme == .dark ? "dark" : "light")", size: size, scheme: scheme)
        }
    }

    private func page(_ link: SessionLink, waits: [UUID: SessionLinkWait] = [:]) -> some View {
        let models = Dictionary(link.members.map { ($0.panelID, $0.provider == .codex ? "gpt-6.1-sol" : "claude-opus-5-5") }, uniquingKeysWith: { first, _ in first })
        let details = HubDetailsTeam(link: link, waits: waits) { models[$0.panelID] }
        return HubDetailsContent(
            title: "Solver study",
            subtitle: HubDetailsHeading.subtitle(memberCount: link.currentMembers.count, startedAt: link.createdAt, now: link.createdAt, format: HubDetailsFixtures.format),
            link: link, waits: waits, team: details, back: {},
            actions: { _ in HubDetailsRowActions(openTerminal: {}) }
        )
    }

    @Test func firstTeam() throws {
        let (link, _, _, _, _) = HubVASTests.withTechnicalLead()
        let waits: [UUID: SessionLinkWait] = [:]
        try write(page(link, waits: waits), "first-team-details", size: CGSize(width: 1_000, height: 640))
        let everyone = SessionLinkConversation(agents: Set(link.currentMembers.map(\.panelID)))
        let members = HubMembersView(link: link, members: HubHome.members(of: everyone, in: link), waits: waits, back: {}, focusTerminal: { _ in })
        try write(members, "first-team-members", size: CGSize(width: 420, height: 560), ground: .traceSurface)
    }

}
