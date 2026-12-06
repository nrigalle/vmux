import CmuxTrace
import Foundation
import SwiftUI
import Testing
@testable import CmuxTraceUI

/// Draws what hiring adds to the hub and to the Details page to PNG files for a look at the
/// design, when `TRACE_RENDER_DIR` names a folder; otherwise these do nothing. Files are named
/// `hiring-<what>-<appearance>.png`.
@MainActor
@Suite("Hub hiring renders")
struct HubHiringRenderTests {
    /// The mock-up's panel, in points.
    private static let panel = CGSize(width: 420, height: 800)

    private func write(_ view: some View, _ name: String, size: CGSize = HubHiringRenderTests.panel, ground: Color = .traceSurface) throws {
        for scheme in [ColorScheme.dark, .light] {
            try ViewRenderer.write(view.background(ground), named: "hiring-\(name)-\(scheme == .dark ? "dark" : "light")", size: size, scheme: scheme)
        }
    }

    private func conversation(_ team: HubMockupTeam, _ conversation: SessionLinkConversation) -> some View {
        HubConversationView(
            link: team.link,
            summary: team.summary(of: conversation),
            posts: team.posts(of: conversation),
            waits: team.waits,
            attention: LinkAttentionArea(link: team.link, waits: team.waits, storageError: nil, focusTerminal: { _ in }, update: { _ in }),
            sendError: nil,
            draft: .constant(""),
            back: {},
            send: { _ in },
            focusTerminal: { _ in },
        )
    }

    // MARK: Notices

    /// The mock-up's own conversation, with its "Backend hired Tests · 13:58".
    @Test func theNoticeOfAHireAsTheMockupDrawsIt() throws {
        var team = HubMockupTeam.withHires()
        team.writeGroupConversation()
        try write(conversation(team, team.group), "notices")
        try write(conversation(team, team.group), "notices-360", size: CGSize(width: 360, height: 800))
    }

    /// A hire, a dismissal by a member, a removal by the person and long names, in one thread.
    @Test func everyNoticeOfATeamAndLongNames() throws {
        var team = HubMockupTeam(longNames: true, linked: 3)
        let tests = team.hire("Tests fixtures and load checks", role: "Writes and runs the tests", panelID: team.tests, by: team.backend, at: team.time(13, 58))
        team.post(from: team.backend, to: [team.frontend, tests], "Export endpoint is on branch export-api.", at: team.time(14, 12))
        team.post(from: tests, to: [team.backend, team.frontend], "2 failures in test_export_dates.", at: team.time(14, 24))
        team.dismiss(tests, by: team.backend, at: team.time(14, 40))
        try write(conversation(team, team.group), "notices-long-names")
    }

    // MARK: A member that left

    private func teamThatLostTests() -> HubMockupTeam {
        var team = HubMockupTeam.withHires()
        team.writeGroupConversation()
        team.post(from: team.backend, to: [team.tests], "Rerun the export tests.", at: team.time(14, 50), states: [team.tests: .queued])
        team.post(from: nil, to: [team.tests], "Which fixtures cover the offset?", at: team.time(14, 52))
        team.post(from: team.tests, to: [SessionLink.ownerID], "Three time zones, in tests/fixtures/zones.", at: team.time(14, 53))
        team.dismiss(team.tests, by: team.backend, at: team.time(15, 2))
        return team
    }

    @Test func aConversationThatLostAMember() throws {
        let team = teamThatLostTests()
        try write(conversation(team, team.group), "left-conversation")
        try write(conversation(team, SessionLinkConversation(agents: [team.tests])), "left-own-line")
        try write(conversation(team, SessionLinkConversation(agents: [team.backend, team.tests])), "left-not-sent")
    }

    @Test func theMembersOfAConversationThatLostOne() throws {
        let team = teamThatLostTests()
        let members = HubMembersView(link: team.link, members: team.summary(of: team.group).members, waits: team.waits, back: {}, focusTerminal: { _ in })
        try write(members, "left-members")
    }

    /// The hub's home while a hire starts, and once one did not start: the line under the
    /// title, and the area under the header.

    // MARK: Reports

    // MARK: Ten colors

    /// The ten colors and the two that come after them, wherever a name or initials sit: the
    /// hub's surface, a control's ground (a pinned row, a bubble), a row under the pointer,
    /// and the Details page's canvas.
    @Test func theTenColorsWhereverTheySit() throws {
        let link = HubTeamFixtures.team(of: 12)
        let members = HubMember.all(in: link)
        func column(_ title: String, ground: Color, @ViewBuilder cell: @escaping (HubMember) -> some View) -> some View {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).cmuxFont(size: 11, weight: .semibold).foregroundStyle(Color.traceTertiary).frame(height: 28)
                ForEach(members) { member in
                    cell(member).frame(height: 46)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
            .frame(width: 190, alignment: .leading)
            .background(ground)
        }
        func named(_ member: HubMember, size: CGFloat) -> some View {
            HStack(spacing: 8) {
                HubAvatar(member: member, size: size)
                Text(member.member.name).cmuxFont(size: 12, weight: .semibold).foregroundStyle(Color.traceMember(member.index))
            }
        }
        let sheet = HStack(alignment: .top, spacing: 0) {
            column("Surface, disc of 40", ground: .traceSurface) { named($0, size: 40) }
            column("Control, disc of 26", ground: .traceControl) { named($0, size: 26) }
            column("Hover, disc of 30", ground: .traceSurface) { member in
                named(member, size: 30)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                    .frame(height: 40)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.traceHover.opacity(0.35)))
            }
            column("Canvas, Details disc", ground: .traceCanvas) { member in
                HStack(spacing: 10) {
                    HubDetailsAvatar(member: member)
                    Text(member.member.name).cmuxFont(size: 13, weight: .bold).foregroundStyle(Color.traceText)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        try write(sheet, "colors", size: CGSize(width: 760, height: 600))
    }

    /// A team of ten that all write in one conversation, and its chat list.
    @Test func aTeamOfTenInAConversation() throws {
        var link = HubTeamFixtures.team(of: 10, createdAt: Calendar.current.startOfDay(for: Date()).addingTimeInterval(13 * 3600))
        let everyone = link.members.map(\.panelID)
        var reference = 0
        for (place, member) in link.members.enumerated() {
            let date = link.createdAt.addingTimeInterval(TimeInterval(place * 700))
            var postID: String?
            for recipient in everyone where recipient != member.panelID {
                reference += 1
                let id = String(format: "%012x", reference)
                link.log.append(SessionLinkMessage(
                    id: id, kind: .message, from: member.panelID, to: recipient, text: "Part \(place + 1) is ready on its branch.", createdAt: date,
                    state: .sent(at: date), postID: postID ?? id, audience: everyone.filter { $0 != member.panelID }
                ))
                postID = postID ?? id
            }
        }
        let conversation = SessionLinkConversation(agents: Set(everyone))
        let posts = link.posts.filter { $0.conversation == conversation }.map(\.post)
        let view = HubConversationView(
            link: link, summary: HubHome.summary(of: conversation, posts: posts, in: link), posts: posts, waits: [:],
            attention: LinkAttentionArea(link: link, waits: [:], storageError: nil, focusTerminal: { _ in }, update: { _ in }),
            sendError: nil, draft: .constant(""), back: {}, send: { _ in }, focusTerminal: { _ in }
        )
        try write(view, "ten-conversation", size: CGSize(width: 420, height: 1_000))
    }

    // MARK: Details

    private func page(_ team: HubMockupTeam, models: [UUID: String] = [:], width: CGFloat = 880) -> some View {
        let details = HubDetailsTeam(link: team.link, waits: team.waits) { models[$0.panelID] }
        return HubDetailsContent(
            title: "Billing export",
            subtitle: HubDetailsHeading.subtitle(memberCount: HubMember.current(in: team.link).count, startedAt: team.link.createdAt, now: team.time(15, 30), format: HubDetailsFixtures.format),
            link: team.link,
            waits: team.waits,
            team: details,
            back: {},
            actions: { _ in HubDetailsRowActions(openTerminal: {}) }
        )
    }

    private func teamThatHires() -> (team: HubMockupTeam, models: [UUID: String]) {
        var team = HubMockupTeam.withHires()
        team.pendingHire("Load", role: "Load tests of the export", by: team.backend, at: team.time(15, 10), provider: .codex, model: "gpt-6.1-sol", effort: "medium")
        team.pendingHire("Docs", as: .technicalLead, role: "Writes the changelog", by: team.ceo, at: team.time(15, 11), failed: "The model is not installed: gpt-6-astra.", provider: .codex, model: "gpt-6-astra", effort: "ultra")
        return (team, [team.ceo: "claude-opus-5-5", team.backend: "gpt-6.1-sol", team.frontend: "claude-sonnet-5"])
    }

    @Test func theDetailsPageOfATeamThatHires() throws {
        let (team, models) = teamThatHires()
        try write(page(team, models: models), "details", size: CGSize(width: 880, height: 760), ground: .traceCanvas)
        try write(page(team, models: models), "details-620", size: CGSize(width: 620, height: 760), ground: .traceCanvas)
        try write(page(team, models: models), "details-1200", size: CGSize(width: 1_200, height: 760), ground: .traceCanvas)
    }

    @Test func theDetailsPageWhoseHiresAskFirst() throws {
        var (team, models) = teamThatHires()
        team.change { $0.hirePermissions = .askFirst }
        try write(page(team, models: models), "details-ask-first", size: CGSize(width: 880, height: 760), ground: .traceCanvas)
    }

    /// The rows with their "…" menu showing, as under the pointer.
    @Test func theRowsWithTheirMenuShowing() throws {
        let (team, models) = teamThatHires()
        let details = HubDetailsTeam(link: team.link, waits: team.waits) { models[$0.panelID] }
        let needs = HubDetailsNeeds(rows: details.rows, pending: details.pending, titles: (model: "Model", reportsTo: "Reports to", action: "Open terminal"))
        let layout = HubDetailsColumns.layout(pageWidth: 880, needs: needs)
        let table = VStack(spacing: 0) {
            HubDetailsHeaderRow(columns: layout.columns)
            ForEach(details.entries) { entry in
                switch entry {
                case let .member(row):
                    HubDetailsRowContent(
                        row: row, columns: layout.columns, link: team.link, waits: team.waits, showsSeparator: true, showsMore: true,
                        actions: HubDetailsRowActions(openTerminal: {})
                    )
                case let .pending(row):
                    HubDetailsPendingRowView(row: row, columns: layout.columns, showsSeparator: true, clear: {})
                }
            }
        }
        .padding(.horizontal, layout.margin)
        .padding(.top, 20)
        .frame(maxHeight: .infinity, alignment: .top)
        try write(table, "details-rows-menu", size: CGSize(width: 880, height: 480), ground: .traceCanvas)
    }

    // MARK: A team of one

    /// The hub and the Details page of a team of one: a CEO that has hired nobody yet.

}
