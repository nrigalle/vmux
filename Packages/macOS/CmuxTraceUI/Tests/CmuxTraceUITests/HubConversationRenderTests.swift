import CmuxTrace
import Foundation
import SwiftUI
import Testing
@testable import CmuxTraceUI

/// Draws the hub's conversation screens to PNG files for a look at the design, when
/// `TRACE_RENDER_DIR` names a folder; otherwise these do nothing.
///
/// Each screen is drawn at the hub's narrowest width, the mock-up's and its widest, in both
/// appearances, with the content of the approved mock-up
/// (`.trace-dev/mockups/hub/project/Conversation.dc.html`, `CEO.dc.html`) or with the hard
/// cases: long names, long text, a delivery that reached some and needs the person.
@MainActor
@Suite("Hub conversation renders")
struct HubConversationRenderTests {
    /// Panel widths, in points: the narrowest, the mock-up's, the widest.
    private static let widths: [CGFloat] = [360, 420, 520]
    /// The mock-up's artboard height, in points.
    private static let height: CGFloat = 800

    /// Writes a screen as `<name>-<width>-<appearance>.png`, once per width and appearance.
    private func write(_ view: some View, named name: String, widths: [CGFloat] = HubConversationRenderTests.widths) throws {
        for width in widths {
            for scheme in [ColorScheme.dark, .light] {
                try ViewRenderer.write(
                    view.background(Color.traceSurface),
                    named: "\(name)-\(Int(width))-\(scheme == .dark ? "dark" : "light")",
                    size: CGSize(width: width, height: Self.height),
                    scheme: scheme
                )
            }
        }
    }

    private func conversation(
        _ team: HubMockupTeam, _ conversation: SessionLinkConversation, draft: String = "", sendError: String? = nil, storageError: String? = nil
    ) -> some View {
        HubConversationView(
            link: team.link,
            summary: team.summary(of: conversation),
            posts: team.posts(of: conversation),
            waits: team.waits,
            attention: LinkAttentionArea(link: team.link, waits: team.waits, storageError: storageError, focusTerminal: { _ in }, update: { _ in }),
            sendError: sendError,
            draft: .constant(draft),
            back: {},
            send: { _ in },
            focusTerminal: { _ in },
        )
    }

    private func members(_ team: HubMockupTeam, _ conversation: SessionLinkConversation) -> some View {
        HubMembersView(link: team.link, members: team.summary(of: conversation).members, waits: team.waits, back: {}, focusTerminal: { _ in })
    }

    private func info(_ team: HubMockupTeam, _ conversation: SessionLinkConversation, postID: String) throws -> some View {
        let post = try #require(team.posts(of: conversation).first { $0.id == postID })
        return HubMessageInfo(
            link: team.link, post: post, members: team.summary(of: conversation).members,
            back: {}
        )
    }

    /// A post of the person to the group that reached Backend, sits unsubmitted in Frontend's
    /// prompt and waits for Tests, which waits on the person.
    private func partlyDelivered(_ team: inout HubMockupTeam) -> String {
        let sent = team.time(14, 36)
        return team.post(from: nil, to: [team.backend, team.frontend, team.tests], "Rerun the export tests once the offset fix is merged.", at: sent, states: [
            team.frontend: .queued,
            team.tests: .queued,
        ])
    }

    private static let longText = """
    Here is the whole plan for the export, so nobody has to ask twice. First the endpoint: GET /exports/{id}.csv streams the rows in batches of 5,000 and never loads a month in memory. Dates are ISO 8601 with the offset, amounts are in minor units with the currency beside them, and the header row is fixed by docs/export-columns.md.

    Second, the dialog: one button on the invoices page, a date range, and a note when the range holds more than 200,000 rows. The download starts in the background and the page stays usable.

    Third, the tests: fixtures for three time zones, an empty month, a month with refunds, and a file large enough to prove the streaming. Nothing merges until Review has read the diff and Tests is green on main.
    """

    // MARK: The two screens of the mock-up

    @Test func aGroupConversation() throws {
        var team = HubMockupTeam()
        team.writeGroupConversation()
        try write(conversation(team, team.group), named: "conversation")
    }

    @Test func thePersonsLineWithTheCEO() throws {
        var team = HubMockupTeam()
        team.writeCEOLine()
        try write(conversation(team, team.ceoLine), named: "ceo")
    }

    // MARK: What the conversation must never hide

    @Test func aPostThatReachedSomeAndNeedsThePersonWithARefusedDraft() throws {
        var team = HubMockupTeam()
        team.writeGroupConversation()
        _ = partlyDelivered(&team)
        let view = conversation(
            team, team.group,
            draft: "And tell me when it is green.",
            // The sentence the hub shows the person, not the one agents read.
            sendError: HubRefusal(error: .notSaved).sentence
        )
        try write(view, named: "conversation-partial")
    }

    @Test func aPausedTeamSeenFromAConversation() throws {
        var team = HubMockupTeam()
        team.writeGroupConversation()
        team.post(from: nil, to: [team.backend, team.frontend, team.tests], "Hold on, I am reading the diff.", at: team.time(14, 36), states: [
            team.backend: .queued, team.frontend: .queued, team.tests: .queued,
        ])
        team.change { $0.pause(.byPerson) }
        try write(conversation(team, team.group), named: "conversation-paused", widths: [360, 520])
    }

    @Test func aLineWithAnAgentThatIsNotRunningAndHasNoRole() throws {
        var team = HubMockupTeam()
        team.change { $0.members[4].role = "" }
        team.waits[team.review] = .notRunning
        let line = SessionLinkConversation(agents: [team.review])
        team.post(from: nil, to: [team.review], "Review export-api once Tests is green.", at: team.time(13, 52), states: [team.review: .queued])
        try write(conversation(team, line), named: "line-not-running", widths: [360])
    }

    // MARK: Members

    @Test func theMembersOfAConversation() throws {
        var team = HubMockupTeam()
        team.writeGroupConversation()
        try write(members(team, team.group), named: "members")
    }

    // MARK: Message info

    @Test func messageInfoOfAPostThatReachedSome() throws {
        var team = HubMockupTeam()
        team.writeGroupConversation()
        let postID = partlyDelivered(&team)
        try write(info(team, team.group, postID: postID), named: "info-partial")
    }

    @Test func messageInfoOfAnAgentsPostAndOfOneForThePersonAlone() throws {
        var team = HubMockupTeam()
        team.writeGroupConversation()
        let fromBackend = try #require(team.posts(of: team.group).last)
        try write(info(team, team.group, postID: fromBackend.id), named: "info-agent", widths: [360])

        team.writeCEOLine()
        let forPerson = team.post(from: team.ceo, to: [SessionLink.ownerID], "Export works end to end. Frontend dialog is next.", at: team.time(14, 45))
        try write(info(team, team.ceoLine, postID: forPerson), named: "info-for-you", widths: [360])
    }

    // MARK: Long names and long text

    @Test func longNamesAndLongText() throws {
        var team = HubMockupTeam(longNames: true)
        team.writeGroupConversation()
        team.post(from: team.frontend, to: [team.backend, team.tests], Self.longText, at: team.time(14, 33))
        let postID = partlyDelivered(&team)
        let long = team.post(from: nil, to: [team.backend, team.frontend, team.tests], Self.longText, at: team.time(14, 38))
        try write(conversation(team, team.group, draft: "A draft long enough to wrap in the field: rerun the export tests once the offset fix is merged, then tell me."), named: "long-conversation", widths: [360, 520])
        try write(members(team, team.group), named: "long-members", widths: [360, 520])
        try write(info(team, team.group, postID: postID), named: "long-info", widths: [360, 520])
        try write(info(team, team.group, postID: long), named: "long-info-full", widths: [360])
    }

    /// Messages of a middling length: one that fits its twelve lines and shows whole, two that
    /// do not and offer the rest. No count of characters tells them apart at every width.
    @Test func aMessageCutAtItsLinesOffersTheRest() throws {
        var team = HubMockupTeam()
        let sentence = "The export endpoint streams the rows in batches and never loads a month in memory. "
        team.post(from: team.backend, to: [team.frontend, team.tests], String(repeating: sentence, count: 4), at: team.time(14, 12))
        team.post(from: team.frontend, to: [team.backend, team.tests], String(repeating: sentence, count: 7), at: team.time(14, 19))
        team.post(from: nil, to: [team.backend, team.frontend, team.tests], String(repeating: sentence, count: 7), at: team.time(14, 26))
        try write(conversation(team, team.group), named: "cut", widths: [360, 520])
    }

    // MARK: The hub itself

    /// The whole hub on a conversation, built anew over a model that already holds a draft, as
    /// after the hub was hidden or the workspace changed: the field shows what was typed.

}
