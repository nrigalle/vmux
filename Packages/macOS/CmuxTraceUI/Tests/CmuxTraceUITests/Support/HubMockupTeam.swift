import CmuxTrace
import Foundation
@testable import CmuxTraceUI

/// The team of the approved mock-up, with what its conversations hold at the moment the
/// artboards show: the group of Backend, Frontend and Tests, and the person's line with the CEO.
/// Built by hand, message by message, so each delivery sits in the state a render needs.
struct HubMockupTeam {
    private(set) var link: SessionLink
    var waits: [UUID: SessionLinkWait]
    let ceo: UUID
    let backend: UUID
    let frontend: UUID
    let tests: UUID
    let review: UUID

    private var nextReference = 0
    /// Midnight today: the artboards say "Today".
    private let day = Calendar.current.startOfDay(for: Date())

    /// - Parameters:
    ///   - longNames: Names and roles at their longest, to see what a narrow hub does with them.
    ///   - linked: How many of the five the person linked themselves, from the first; the
    ///     others are for ``withHires()`` to hire.
    init(longNames: Bool = false, linked: Int = 5) {
        let ids = (0..<5).map { _ in UUID() }
        (ceo, backend, frontend, tests, review) = (ids[0], ids[1], ids[2], ids[3], ids[4])
        let names = longNames
            ? ["Chief executive of the billing export", "Backend and database migrations lead", "Frontend invoices page and dialogs", "Tests, fixtures and load checks", "Review before every merge to main"]
            : ["CEO", "Backend", "Frontend", "Tests", "Review"]
        let roles = longNames
            ? [
                "Plans the work, assigns it, follows every branch and reports to you with a state, a confidence and a time range",
                "API, database and the export endpoint behind the exports flag, with its migrations and its documentation",
                "Invoices page and download dialog, column order, empty and error states, keyboard and VoiceOver",
                "Writes and runs the tests, keeps the fixtures, reruns after each change and files what fails",
                "",
            ]
            : ["Plans, assigns, reports to you", "API and database", "Invoices page and download dialog", "Writes and runs the tests", "Reviews before merge"]
        link = SessionLink(workspaceID: UUID(), members: Array([
            SessionLinkMember(panelID: ids[0], sessionID: nil, provider: .claude, name: names[0], role: roles[0]),
            SessionLinkMember(panelID: ids[1], sessionID: nil, provider: .codex, name: names[1], role: roles[1], supervisor: ids[0], rank: .technicalLead),
            SessionLinkMember(panelID: ids[2], sessionID: nil, provider: .claude, name: names[2], role: roles[2], supervisor: ids[0], rank: .technicalLead),
            SessionLinkMember(panelID: ids[3], sessionID: nil, provider: .claude, name: names[3], role: roles[3], supervisor: ids[1], rank: .worker),
            SessionLinkMember(panelID: ids[4], sessionID: nil, provider: .codex, name: names[4], role: roles[4], supervisor: ids[0], rank: .worker),
        ].prefix(linked)), brief: "Build the billing export: a CSV download from the invoices page, ISO dates, behind the exports flag.", createdAt: day.addingTimeInterval(13 * 3600 + 31 * 60))
        link.setCEO(ids[0])
        waits = [:]
    }

    /// The conversation of Backend, Frontend and Tests.
    var group: SessionLinkConversation {
        SessionLinkConversation(agents: [backend, frontend, tests])
    }

    /// The person's line with the CEO.
    var ceoLine: SessionLinkConversation {
        SessionLinkConversation(agents: [ceo])
    }

    /// A moment of today, from its hour and minute.
    func time(_ hour: Int, _ minute: Int) -> Date {
        day.addingTimeInterval(TimeInterval(hour * 3600 + minute * 60))
    }

    /// Adds one post: a message per recipient, each in the state given for it (received when
    /// none is). A post from nil is the person's.
    /// - Returns: The post's id.
    @discardableResult
    mutating func post(from author: UUID?, to recipients: [UUID], _ text: String, at date: Date, states: [UUID: SessionLinkMessage.State] = [:]) -> String {
        var postID: String?
        for recipient in recipients {
            nextReference += 1
            let reference = String(format: "%012x", nextReference)
            let state = states[recipient] ?? .sent(at: date.addingTimeInterval(4))
            link.log.append(SessionLinkMessage(
                id: reference, kind: author == nil ? .ownerMessage : .message, from: author, to: recipient, text: text, createdAt: date,
                state: state, postID: postID ?? reference, audience: recipients
            ))
            postID = postID ?? reference
        }
        return postID ?? ""
    }

    /// Adds the CEO's message of the mock-up to the person: where the work stands, in plain
    /// text, as the CEO now writes it.
    mutating func report(at date: Date, decision: String? = "CSV only, or CSV and XLSX? XLSX adds about 1 h.") {
        nextReference += 1
        var text = "Frontend builds the download dialog. Tests fixes 2 date failures.\nDone: export endpoint, branch export-api, 14 tests pass.\nNext: review, then merge behind the exports flag."
        if let decision { text += "\n" + decision }
        link.log.append(SessionLinkMessage(
            id: String(format: "%012x", nextReference), kind: .message, from: ceo, to: SessionLink.ownerID, text: text, createdAt: date,
            state: .sent(at: date), audience: [SessionLink.ownerID]
        ))
    }

    /// The group's conversation as the mock-up shows it.
    mutating func writeGroupConversation() {
        post(from: backend, to: [frontend, tests], "Export endpoint is on branch export-api. GET /exports/{id}.csv streams the rows. 14 tests pass (pytest tests/export).", at: time(14, 12))
        post(from: backend, to: [frontend, tests], "Open point: the column order. Frontend decides.", at: time(14, 12).addingTimeInterval(20))
        post(from: frontend, to: [backend, tests], "Order: date, customer, amount, currency, status. Spec in docs/export-columns.md.", at: time(14, 19))
        post(from: tests, to: [backend, frontend], "2 failures in test_export_dates: the timezone offset is dropped. Log: .runs/tests-0412.txt", at: time(14, 24))
        post(from: nil, to: [backend, frontend, tests], "Use ISO 8601 with the offset everywhere.", at: time(14, 26))
        post(from: backend, to: [frontend, tests], "Done in 3f2a91c. Tests rerun asked.", at: time(14, 31))
    }

    /// The person's line with the CEO as the mock-up shows it.
    mutating func writeCEOLine() {
        post(from: nil, to: [ceo], "Build the billing export: a CSV download from the invoices page, ISO dates, behind the exports flag.", at: time(13, 31))
        report(at: time(14, 32))
        post(from: nil, to: [ceo], "CSV only.", at: time(14, 40), states: [ceo: .attempted(at: time(14, 40))])
    }

    /// The team's conversations as the hub reads them: its posts, hire briefs included.
    var chat: SessionLinkChat {
        SessionLinkChat(link: link)
    }

    /// The posts of a conversation, oldest first.
    func posts(of conversation: SessionLinkConversation) -> [SessionLinkPost] {
        chat.posts(of: conversation)
    }

    /// What a conversation says of what happened to the team, oldest first.
    func notices(of conversation: SessionLinkConversation) -> [HubNotice] {
        HubNotice.all(of: conversation, events: link.events, in: link)
    }

    /// What the hub knows of a conversation.
    func summary(of conversation: SessionLinkConversation) -> HubConversationSummary {
        HubHome.summary(of: conversation, posts: posts(of: conversation), in: link)
    }

    /// Changes the link itself: a pause, a hold, another CEO.
    mutating func change(_ change: (inout SessionLink) -> Void) {
        change(&link)
    }
}
