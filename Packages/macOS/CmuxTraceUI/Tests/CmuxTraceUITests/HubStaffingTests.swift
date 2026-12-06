import AppKit
import CmuxTrace
import Foundation
import SwiftUI
import Testing
@testable import CmuxTraceUI

// L15 (his words of 7 Oct 17:33, item 38): Let go and Bring back as one click each in the
// member list and on Details, no approval round for him, and the roster's labels.

@MainActor
struct HubMemberOperationsTests {
    private let start = HubDetailsFixtures.start.addingTimeInterval(60 * 60)

    /// A hire whose start failed without a conversation can be let go from Details.
    @Test func aFailedStartOffersLetGo() throws {
        var (link, _, _, _, workers) = HubVASTests.withTechnicalLead()
        let worker = workers[0]
        let index = try #require(link.members.firstIndex { $0.panelID == worker })
        link.members[index].sessionID = nil
        _ = link.parkingFailed(worker, during: .bringingBack, reason: "Its agent exited at launch", now: start)
        let label = HubStaffLabel.of(worker, in: link)
        #expect(label.word == "Start failed")
        #expect(label.acts == [.letGo])
        #expect(label.failure == "Its agent exited at launch")
    }

    @Test func detailsAndTheMemberListOfferTheClick() throws {
        var (link, _, _, _, workers) = HubVASTests.withTechnicalLead()
        for worker in workers {
            let index = try #require(link.members.firstIndex { $0.panelID == worker })
            link.members[index].sessionID = SessionID(provider: .claude, nativeID: "session-\(index)")
        }
        _ = HubMemberOperations.perform(.letGo, on: workers[1], in: &link, now: start)
        _ = link.confirmLetGo(workers[1], now: start)
        let details = HubDetailsTeam(link: link, waits: [:]) { _ in nil }
        #expect(details.rows.first { $0.id == workers[0] }?.staff.acts == [.letGo])
        #expect(details.rows.first { $0.id == workers[1] }?.staff.word == "Let go")
        #expect(details.rows.first { $0.id == workers[1] }?.staff.acts == [.bringBack])
        let page = HubDetailsContent(
            title: "Lotus", subtitle: "5 members", link: link, waits: [:], team: details, back: {},
            actions: { _ in HubDetailsRowActions(openTerminal: {}, staff: { _ in nil }) }
        )
        for scheme in [ColorScheme.dark, .light] {
            try ViewRenderer.write(page.background(Color.traceCanvas), named: "wave-l-staffing-\(scheme == .dark ? "dark" : "light")", size: CGSize(width: 1_000, height: 520), scheme: scheme)
        }
    }

    /// A let go that failed, said on its row with why, Retry and Cancel; both appearances.

    /// A member still on the team whose agent stopped or whose pane closed: Bring back right
    /// there, next to Let go, and one click starts it again (the app picks a new pane when its
    /// pane is gone).
    /// Details offers the same click for a closed member.
    @Test func detailsOffersBringBackForAClosedMember() throws {
        let (link, _, _, _, workers) = HubVASTests.withTechnicalLead()
        let details = HubDetailsTeam(link: link, waits: [workers[0]: .notRunning]) { _ in nil }
        #expect(details.rows.first { $0.id == workers[0] }?.staff.acts == [.bringBack])
        #expect(details.rows.first { $0.id == workers[1] }?.staff.acts == [.letGo])
        let page = HubDetailsContent(
            title: "Lotus", subtitle: "5 members", link: link, waits: [workers[0]: .notRunning], team: details, back: {},
            actions: { _ in HubDetailsRowActions(openTerminal: {}, staff: { _ in nil }) }
        )
        for scheme in [ColorScheme.dark, .light] {
            try ViewRenderer.write(page.background(Color.traceCanvas), named: "wave-m-staffing-closed-\(scheme == .dark ? "dark" : "light")", size: CGSize(width: 1_000, height: 520), scheme: scheme)
        }
    }

    /// Through the window's model, as the app does it: saved, and on its way back.
    /// A missing CEO or CTO comes back to the same conversation in one click, through the app:
    /// no Let go first, and the team's record does not change.

    /// A team the person paused shows that state at the top with a Resume action.
    @Test func aPausedTeamSaysItsMessagesArePaused() {
        var (link, _, _, _, _) = HubVASTests.withTechnicalLead()
        link.pause(.byPerson)
        var resumed = 0
        let area = LinkAttentionArea(link: link, waits: [:], storageError: nil, focusTerminal: { _ in }, update: { _ in resumed += 1 })
        #expect(area.issue?.title == "Messages are paused")
        #expect(area.issue?.action == "Resume messages")
        area.issue?.perform()
        #expect(resumed == 1)
    }

    /// A failed operation exposes only its actual cause and the matching lifecycle action.
    @Test func failedOperationsShowTheirCause() throws {
        var (link, _, _, _, workers) = HubVASTests.withTechnicalLead()
        let worker = workers[0]
        let index = try #require(link.members.firstIndex { $0.panelID == worker })
        link.members[index].sessionID = SessionID(provider: .claude, nativeID: "saved-conversation")
        _ = link.parkingFailed(worker, during: .lettingGo, reason: "The owned PID changed.", now: start)
        #expect(HubStaffLabel.of(worker, in: link).acts == [.letGo])
        #expect(HubStaffLabel.of(worker, in: link).failure == "The owned PID changed.")
        _ = link.parkingFailed(worker, during: .bringingBack, reason: "The saved session file is gone.", now: start)
        #expect(HubStaffLabel.of(worker, in: link).acts == [.bringBack])
        #expect(HubStaffLabel.of(worker, in: link).failure == "The saved session file is gone.")
    }

    /// Both roster buttons route directly to the app's shared lifecycle operation.
    @Test func rosterButtonsCallTheHost() {
        var (link, _, _, _, workers) = HubVASTests.withTechnicalLead()
        var actions: [HubRecoveryAction] = []
        let before = link
        #expect(HubMemberOperations.perform(.letGo, on: workers[0], in: &link) { actions.append($0); return nil } == nil)
        #expect(HubMemberOperations.perform(.bringBack, on: workers[0], in: &link) { actions.append($0); return nil } == nil)
        #expect(actions == [.letGo, .bringBack])
        #expect(link == before)
    }
}
