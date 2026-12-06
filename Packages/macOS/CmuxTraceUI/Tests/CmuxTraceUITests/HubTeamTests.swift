import CmuxTrace
import Foundation
import Testing
@testable import CmuxTraceUI

/// What hiring changes in what the hub knows of a team: each member's own color, the notices of
/// what happened, and the members that left.
@MainActor
struct HubTeamTests {
    // MARK: Colors

    @Test func aMemberIsDrawnInTheColorTheTeamGaveItNotInThatOfItsPlace() {
        var team = HubMockupTeam()
        team.setColor(7, of: team.backend)

        let everyone = HubMember.all(in: team.link)
        #expect(everyone.map(\.index) == [0, 7, 2, 3, 4])
        // The same color wherever the member shows: a conversation, a post's recipients, Details.
        #expect(team.summary(of: team.group).members.map(\.index) == [7, 2, 3])
        #expect(HubDetailsTeam(link: team.link, waits: [:]) { _ in nil }.rows.first { $0.member.id == team.backend }?.member.index == 7)
    }

    @Test func aHireTakesTheNextColorAndKeepsItWhenAnotherMemberLeaves() {
        var team = HubMockupTeam.withHires()
        #expect(HubMember.all(in: team.link).map(\.index) == [0, 1, 2, 3, 4])

        team.dismiss(team.frontend, by: nil, at: team.time(15, 0))
        let after = HubMember.all(in: team.link)
        #expect(after.first { $0.id == team.tests }?.index == 3)
        #expect(after.first { $0.id == team.frontend }?.index == 2)
    }

    // MARK: Notices

    @Test func aHireIsSaidWhereItsHirerIsAndWhereTheHireIs() {
        var team = HubMockupTeam.withHires()
        team.writeGroupConversation()

        let inGroup = team.notices(of: team.group)
        #expect(inGroup.map(\.words) == ["Backend hired Tests"])
        #expect(inGroup.first?.at == team.time(13, 58))
        // The CEO's line holds the CEO, who hired Review; Backend's hire is not said there.
        #expect(team.notices(of: team.ceoLine).map(\.words) == ["CEO hired Review"])
        // The person's own line with the hire says where it comes from.
        let testsLine = SessionLinkConversation(agents: [team.tests])
        #expect(team.notices(of: testsLine).map(\.words) == ["Backend hired Tests"])
        // Frontend hired nobody and was hired by nobody.
        #expect(team.notices(of: SessionLinkConversation(agents: [team.frontend])).isEmpty)
    }

    @Test func aDismissalNamesWhoDecidedItAndARemovalByThePersonSaysYou() {
        var team = HubMockupTeam.withHires()
        team.dismiss(team.tests, by: team.backend, at: team.time(15, 2))
        team.dismiss(team.review, by: nil, at: team.time(15, 5))

        #expect(team.notices(of: team.group).map(\.words) == ["Backend hired Tests", "Backend dismissed Tests"])
        let reviewLine = SessionLinkConversation(agents: [team.review])
        #expect(team.notices(of: reviewLine).map(\.words) == ["CEO hired Review", "You removed Review from the team"])
        // The person's removal is said where the removed member is, not in the CEO's line.
        #expect(team.notices(of: team.ceoLine).map(\.words) == ["CEO hired Review"])
    }

    @Test func aNoticeReadsItsWordsThenItsTime() {
        #expect(HubNotice.line("Backend hired Tests", time: "13:58") == "Backend hired Tests · 13:58")
    }

    @Test func aNoticeSitsAtItsTimeInTheThreadUnderItsDayAndEndsTheRunBeforeIt() {
        var team = HubMockupTeam.withHires()
        team.writeGroupConversation()
        team.dismiss(team.tests, by: team.backend, at: team.time(14, 12).addingTimeInterval(10))
        let posts = team.posts(of: team.group)
        let notices = team.notices(of: team.group)

        let transcript = HubTranscript(posts: posts, agentCount: 3, notices: notices)
        let kinds = transcript.items.map { item -> String in
            switch item {
            case .day: "day"
            case .joined: "joined"
            case let .notice(notice): notice.words
            case let .message(message): message.position.rawValue
            }
        }
        // The hire is older than every message: it opens the day. The dismissal falls between
        // Backend's two messages of 14:12, which are then two groups of one.
        #expect(kinds == [
            "day", "Backend hired Tests", "single", "Backend dismissed Tests", "single", "single", "single", "joined", "single", "single",
        ])
    }

    @Test func aThreadOfNoticesAloneStillShowsThem() {
        let team = HubMockupTeam.withHires()
        let notices = team.notices(of: team.group)
        let transcript = HubTranscript(posts: [], agentCount: 3, notices: notices)
        #expect(transcript.items.count == 2)
        #expect(transcript.items.last == .notice(notices[0]))
    }

    @Test func eventsAreNeverPostsNorUnread() {
        var team = HubMockupTeam.withHires()
        team.dismiss(team.review, by: nil, at: team.time(15, 5))
        #expect(team.link.posts.isEmpty)
        #expect(team.link.unreadForOwner == 0)
        let home = HubHome(link: team.link, chat: team.chat)
        // Only the hire briefs make conversations: the hirer's with its hire, never unread.
        #expect(Set(home.conversations.map(\.conversation)) == [
            SessionLinkConversation(agents: [team.backend, team.tests]), SessionLinkConversation(agents: [team.ceo, team.review]),
        ])
        #expect(home.conversations.allSatisfy { $0.unread == 0 })
        #expect(home.pinned?.unread == 0)
    }

    /// Plan point 6: a hire's brief is shown, as its hirer's message in their conversation,
    /// marked as a brief and never counted unread.
    @Test func aHireBriefIsItsHirersPostInTheirConversation() throws {
        let team = HubMockupTeam.withHires()
        let brief = try #require(team.posts(of: SessionLinkConversation(agents: [team.backend, team.tests])).first)
        #expect(brief.isBrief)
        #expect(brief.author == .member(team.backend))
        #expect(brief.text == "Introduction of Tests.")
        #expect(!brief.isToOwner)
        // A member the person linked has no brief: its introduction stays the app's own.
        #expect(team.posts(of: SessionLinkConversation(agents: [team.frontend])).isEmpty)
    }

    // MARK: Members that left

    @Test func aMemberThatLeftKeepsItsNameAndColorOnWhatItWrote() {
        var team = HubMockupTeam.withHires()
        team.writeGroupConversation()
        team.dismiss(team.tests, by: team.backend, at: team.time(15, 2))

        let summary = team.summary(of: team.group)
        let tests = summary.members.first { $0.id == team.tests }
        #expect(tests?.member.name == "Tests")
        #expect(tests?.index == 3)
        #expect(tests?.isCurrent == false)
        #expect(tests?.leftAt == team.time(15, 2))
        // The conversation keeps the name it had: it is still the one of those three.
        #expect(summary.title == "Backend, Frontend, and Tests" || summary.title == "Backend, Frontend, Tests")
    }

    @Test func countsAndCaptionsCountTheMembersStillThere() {
        var team = HubMockupTeam.withHires()
        team.writeGroupConversation()
        let activity: (UUID) -> HubMemberActivity? = { $0 == team.backend || $0 == team.tests ? .working : nil }
        #expect(team.summary(of: team.group).caption(waits: team.waits, activity: activity).text == "3 members and you · 2 working")

        team.dismiss(team.tests, by: team.backend, at: team.time(15, 2))
        let summary = team.summary(of: team.group)
        #expect(summary.currentMembers.map(\.member.name) == ["Backend", "Frontend"])
        #expect(summary.leavers.map(\.member.name) == ["Tests"])
        // Tests' screen may still say it works: it left, and is counted nowhere.
        #expect(summary.caption(waits: team.waits, activity: activity).text == "2 members and you · 1 working")
        #expect(summary.working(waits: team.waits, activity: activity).map(\.member.name) == ["Backend"])
        #expect(LinkSummary(link: team.link, waits: team.waits, activity: activity).text == "4 members, 1 working")
        #expect(HubDetailsHeading.subtitle(memberCount: HubMember.current(in: team.link).count, startedAt: team.link.createdAt, now: team.link.createdAt, format: HubDetailsFixtures.format).hasPrefix("4 members"))
    }

    @Test func oneMemberLeftInAConversationIsCountedInTheSingular() {
        var team = HubMockupTeam.withHires()
        let pair = SessionLinkConversation(agents: [team.backend, team.tests])
        team.dismiss(team.tests, by: team.backend, at: team.time(15, 2))
        let summary = HubHome.summary(of: pair, posts: [], in: team.link)
        #expect(summary.caption(waits: [:]) == .words(["1 member and you", "1 member"]))
    }

    @Test func everyoneIsTheTeamAsItIsNow() {
        var team = HubMockupTeam.withHires()
        let five = SessionLinkConversation(agents: [team.ceo, team.backend, team.frontend, team.tests, team.review])
        let four = SessionLinkConversation(agents: [team.ceo, team.backend, team.frontend, team.review])
        #expect(HubHome.isEveryone(five, in: team.link))

        team.dismiss(team.tests, by: team.backend, at: team.time(15, 2))
        #expect(!HubHome.isEveryone(five, in: team.link))
        #expect(HubHome.isEveryone(four, in: team.link))
        #expect(HubHome.summary(of: four, posts: [], in: team.link).title == "Everyone")
        // The old one is named by who was in it.
        #expect(HubHome.summary(of: five, posts: [], in: team.link).title.contains("Tests"))
    }

    @Test func aConversationThatLostAMemberTakesNoMessageAndPointsToTheOnesStillThere() {
        var team = HubMockupTeam.withHires()
        team.writeGroupConversation()
        #expect(team.summary(of: team.group).takesMessages)
        #expect(team.summary(of: team.group).leftSentence == nil)

        team.dismiss(team.tests, by: team.backend, at: team.time(15, 2))
        let summary = team.summary(of: team.group)
        #expect(!summary.takesMessages)
        #expect(summary.leftSentence == "Tests left the team.")
        #expect(summary.conversationOfThoseLeft == SessionLinkConversation(agents: [team.backend, team.frontend]))
        #expect(summary.audience == "Backend and Frontend")

        // Its one agent left: nobody is there to write to.
        let line = HubHome.summary(of: SessionLinkConversation(agents: [team.tests]), posts: [], in: team.link)
        #expect(!line.takesMessages)
        #expect(line.conversationOfThoseLeft == nil)
    }

    @Test func aMessageThatWaitedForAMemberThatLeftSaysSo() {
        var team = HubMockupTeam.withHires()
        team.post(from: team.backend, to: [team.tests], "Rerun the export tests.", at: team.time(15, 0), states: [team.tests: .queued])
        team.dismiss(team.tests, by: team.backend, at: team.time(15, 2))

        let waiting = team.link.log.last { $0.to == team.tests && !$0.isFromApp }
        #expect(waiting.map { LinkDeliveryState(message: $0).text } == "Cancelled")
    }

    @Test func aMemberThatLeftIsOfferedNowhereAsSomeoneToWriteToOrToChoose() {
        var team = HubMockupTeam.withHires()
        team.dismiss(team.tests, by: team.backend, at: team.time(15, 2))
        #expect(HubWriteTargets.all(in: team.link).map(\.title) == ["Everyone", "CEO", "Backend", "Frontend", "Review"])
        #expect(HubMember.current(in: team.link).map(\.member.name) == ["CEO", "Backend", "Frontend", "Review"])
        #expect(LinkPanelTitle.name(of: team.link) == "CEO, Backend, Frontend, Review")
    }

    @Test func aHireThatIsStartingIsCountedNowhereAmongTheMembers() {
        var team = HubMockupTeam.withHires()
        team.pendingHire("Docs", role: "Writes the changelog", by: team.frontend, at: team.time(15, 10))
        #expect(HubMember.all(in: team.link).count == 5)
        #expect(LinkSummary(link: team.link, waits: [:]).text == "5 members · 1 hire starting")
        team.pendingHire("Load", by: team.backend, at: team.time(15, 11))
        #expect(LinkSummary(link: team.link, waits: [:], activity: { $0 == team.ceo ? .working : nil }).text == "5 members, 1 working · 2 hires starting")
        // A hire whose start failed is not on its way any more.
        var failed = HubMockupTeam.withHires()
        failed.pendingHire("Docs", by: failed.frontend, at: failed.time(15, 10), failed: "The model is not installed.")
        #expect(LinkSummary(link: failed.link, waits: [:]).text == "5 members")
    }
    @Test func everyPostAndEveryNoticeIsInTheTranscript() {
        var team = HubMockupTeam.withHires()
        team.writeGroupConversation()
        team.dismiss(team.tests, by: team.backend, at: team.time(14, 30))
        let posts = team.posts(of: team.group)
        let notices = team.notices(of: team.group)

        let transcript = HubTranscript(posts: posts, agentCount: 3, notices: notices)
        let said = transcript.items.compactMap { item -> String? in
            if case let .notice(notice) = item { notice.words } else { nil }
        }
        // Every post is in the transcript, so every notice is: the hire of 13:58 and the
        // dismissal of 14:30, each at its time.
        #expect(said == ["Backend hired Tests", "Backend dismissed Tests"])
        #expect(transcript.posts.map(\.id) == posts.map(\.id))
    }

}
