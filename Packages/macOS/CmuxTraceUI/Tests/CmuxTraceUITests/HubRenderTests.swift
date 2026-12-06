import CmuxTrace
import Foundation
import SwiftUI
import Testing
@testable import CmuxTraceUI

/// Draws the hub's screens to PNG files for a look at the design, when `TRACE_RENDER_DIR` names
/// a folder; otherwise these do nothing.
///
/// Two sets. The first three tests draw the hub with the content of the mock-up the owner approved
/// (`.trace-dev/mockups/hub/project/`), at the mock-up's sizes, so each PNG can be laid beside
/// its artboard. The others draw the states the agreed plan asks to see before a release (G2,
/// last item), at the panel's narrowest and widest, in both appearances.
@MainActor
@Suite("Hub renders")
struct HubRenderTests {
    // MARK: The mock-up's three screens

    /// `Main.dc.html`, the hub's panel: 400 points wide, 713 high under the window's title bar.
    @Test func homeAsInTheMockup() throws {
        guard ViewRenderer.directory != nil else { return }
        try renderHub(.mockup(), named: "mockup-home", size: CGSize(width: 400, height: 713), footer: .mockup)
    }

    /// `Conversation.dc.html`: Backend, Frontend and Tests, 420 by 800.
    @Test func groupConversationAsInTheMockup() throws {
        guard ViewRenderer.directory != nil else { return }
        try renderHub(.mockup(), named: "mockup-conversation", size: CGSize(width: 420, height: 800), conversation: [1, 2, 3])
    }

    /// `CEO.dc.html`: the person's line with the CEO, their answer on its way, 420 by 800.
    @Test func ceoLineAsInTheMockup() throws {
        guard ViewRenderer.directory != nil else { return }
        try renderHub(.mockup(answering: true), named: "mockup-ceo", size: CGSize(width: 420, height: 800), conversation: [0])
    }

    // MARK: The states to see before a release

    /// Long names, a long workspace name and long previews in the chat list.
    @Test func homeWithLongNamesAndText() throws {
        try renderStates(.long(), named: "state-home-long", workspace: HubRenderTeam.longWorkspace)
    }

    /// No CEO yet: the setup row, over conversations and over an empty list.
    @Test func homeWithoutACEO() throws {
        try renderStates(.withoutCEO(), named: "state-home-noceo")
        try renderStates(.withoutCEO(conversations: false), named: "state-home-noceo-empty", height: 360)
    }

    /// Counts of unread messages beside the mark of a member that needs the person, and the
    /// attention area that says what it needs.
    @Test func homeWithUnreadAgainstAttention() throws {
        try renderStates(.unreadAgainstAttention(), named: "state-home-unread-attention")
    }

    /// Messages paused by the person: the attention area with its button.
    @Test func homeWhilePaused() throws {
        var team = HubRenderTeam.mockup()
        team.link.pause(.byPerson)
        try renderStates(team, named: "state-home-paused", height: 420)
    }

    /// A conversation with long names in its header and long messages, one past the lines a
    /// bubble shows.
    @Test func conversationWithLongNamesAndText() throws {
        try renderStates(.long(), named: "state-conversation-long", workspace: HubRenderTeam.longWorkspace, conversation: [1, 2, 3])
    }

    /// What the person sent reached some of its recipients only, in each way that can happen.
    @Test func conversationWithPartialDelivery() throws {
        try renderStates(.partialDelivery(), named: "state-conversation-partial", conversation: [1, 2, 3])
    }

    /// The person's first message in a conversation between agents: "You joined the conversation".
    @Test func conversationThePersonJoins() throws {
        try renderStates(.joined(), named: "state-conversation-joined", height: 520, conversation: [1, 2])
    }

    /// The CEO's line with a report whose fields are long and whose figures are unknown.
    @Test func ceoLineWithALongReport() throws {
        try renderStates(.long(), named: "state-ceo-long", workspace: HubRenderTeam.longWorkspace, conversation: [0])
    }

    /// The chat list once the person answered the CEO's question and no newer report came.
    @Test func homeAfterThePersonAnswered() throws {
        var team = HubRenderTeam.mockup(answering: true)
        team.read([0], at: "14:40")
        try renderStates(team, named: "state-home-answered", height: 300)
    }

    /// A workspace with two teams: the hub's title names the team shown and opens a menu.
    @Test func homeWithTwoTeams() throws {
        try renderStates(.mockup(), named: "state-home-two-teams", height: 300, otherTeam: .withoutCEO())
    }

    /// The whole team's conversation: five short names, then seven long ones (the header's discs
    /// stop at four).
    @Test func conversationOfTheWholeTeam() throws {
        try renderStates(.mockup(), named: "state-conversation-everyone-short", height: 320, conversation: Array(0..<5))
        try renderStates(.long(), named: "state-conversation-everyone", height: 420, workspace: HubRenderTeam.longWorkspace, conversation: Array(0..<7))
    }

    /// A long message opened in full, as "Read full message" shows it in place of the thread:
    /// the whole text, then every member it went to with that member's own delivery.
    @Test func messageOpenedInFull() throws {
        guard ViewRenderer.directory != nil else { return }
        let team = HubRenderTeam.long()
        let group = SessionLinkConversation(agents: Set([1, 2, 3].map { team.panels[$0] }))
        let posts = team.link.posts.filter { $0.conversation == group }.map(\.post)
        guard let post = posts.first(where: { $0.text.hasPrefix("1. Checked") }) else { return }
        let members = HubHome.members(of: group, in: team.link)
        for width in [360.0, 520.0] {
            for scheme in [ColorScheme.dark, .light] {
                let view = HubMessageInfo(link: team.link, post: post, members: members, back: {})
                    .background(Color.traceSurface)
                try ViewRenderer.write(view, named: "state-reader-\(Int(width))-\(scheme == .dark ? "dark" : "light")", size: CGSize(width: width, height: 520), scheme: scheme)
            }
        }
    }

    // MARK: Drawing

    /// What stands in for the hub's footer in a render.
    enum Footer {
        /// Whatever the hub draws by itself: nothing here, since no session is indexed.
        case hubs
        /// The mock-up's line, "$8.42 API eq. for these sessions · 12 sent/min", drawn by the
        /// hub's own footer view under the hub.
        case mockup
    }

    /// Draws one state at 360 and 520 points wide, the panel's limits.
    private func renderStates(_ team: HubRenderTeam, named name: String, height: CGFloat = 800, workspace: String = "billing-export", conversation: [Int]? = nil, otherTeam: HubRenderTeam? = nil) throws {
        guard ViewRenderer.directory != nil else { return }
        for width in [360.0, 520.0] {
            try renderHub(team, named: "\(name)-\(Int(width))", size: CGSize(width: width, height: height), workspace: workspace, conversation: conversation, otherTeam: otherTeam)
        }
    }

    /// Draws the hub itself (``StartupHub``) for a team, dark then light.
    /// - Parameters:
    ///   - size: The panel's width and the height it is given, in points.
    ///   - workspace: The workspace's name, which the hub takes as its title.
    ///   - conversation: The members of the conversation to open, by their place in the team;
    ///     nil for the chat list.
    ///   - otherTeam: A second team of the same workspace, nil for a workspace with one.
    private func renderHub(_ team: HubRenderTeam, named name: String, size: CGSize, workspace: String = "billing-export", conversation: [Int]? = nil, footer: Footer = .hubs, otherTeam: HubRenderTeam? = nil) throws {
        for scheme in [ColorScheme.dark, .light] {
            let model = Self.sidebar(showing: [team] + (otherTeam.map { [$0] } ?? []), workspace: workspace)
            guard let linkID = model.links.links.first?.id else { continue }
            model.linkPanelWidth = size.width
            if let conversation {
                model.hubConversations[linkID] = SessionLinkConversation(agents: Set(conversation.map { team.panels[$0] }))
            }
            let now = Date()
            // The hub's own footer speaks only of messages sent in the last minute: the mock-up's
            // line is added under it unless a message of the fixture happens to be that recent.
            let hubFooterIsSilent = team.link.log.compactMap(\.sentAt).allSatisfy { $0 > now || now.timeIntervalSince($0) > 90 }
            let addsMockupFooter = footer == .mockup && hubFooterIsSilent
            let view = VStack(spacing: 0) {
                StartupHub(model: model, linkID: linkID, focusTerminal: { _ in })
                if addsMockupFooter {
                    LinkFooter(cost: PricedCost(usd: 8.42), messageDates: Array(repeating: now, count: 12))
                }
            }
            .background(Color.traceSurface)
            try ViewRenderer.write(view, named: "\(name)-\(scheme == .dark ? "dark" : "light")", size: size, scheme: scheme)
        }
    }

    /// A window's sidebar state with the teams of one workspace, the first of them shown, reading
    /// and writing no file.
    private static func sidebar(showing teams: [HubRenderTeam], workspace: String) -> TraceSidebarModel {
        let nowhere = FileManager.default.temporaryDirectory.appendingPathComponent("cmux-hub-render-\(UUID().uuidString)", isDirectory: true)
        let zone = TimeZone.current
        // Never started, so nothing is read: the hub only asks it for sessions it does not have.
        let sessions = TraceSessionsModel(
            index: SessionIndex(configuration: SessionIndexConfiguration(claudeHomes: [], codexHome: nil, timeZone: zone, cacheURL: nil)),
            pinStore: SessionPinStore(fileURL: nowhere.appendingPathComponent("pins.json")),
            nameStore: SessionNameStore(fileURL: nowhere.appendingPathComponent("names.json")),
            placementDirectory: AgentHookSessionDirectory(stateDirectory: nowhere),
            watcher: TranscriptChangeWatcher(folders: []),
            timeZone: zone
        )
        let links = TraceLinksModel()
        // The model saves the panel's width in its settings: these stay in memory.
        let model = TraceSidebarModel(sessions: sessions, links: links, settings: TraceSettings(defaults: MemoryDefaults()), calendar: .current)
        let workspaceID = teams.first?.link.workspaceID ?? UUID()
        model.update(workspaces: [TraceWorkspaceSnapshot(
            id: workspaceID, title: workspace, directory: nil, gitBranch: nil, isGitDirty: false, pullRequestNumber: nil,
            listeningPorts: [], unreadCount: 0, latestNotificationText: nil, isPinned: false, agentPanels: []
        )], selectedWorkspaceID: workspaceID)
        for team in teams {
            // The model makes its own link; the fixture's conversation then replaces what it holds.
            if let linkID = try? links.create(workspaceID: workspaceID, workspaceName: workspace, members: team.link.members, brief: team.link.brief) {
                var copy = SessionLink(id: linkID, workspaceID: workspaceID, members: team.link.members, brief: team.link.brief, createdAt: team.link.createdAt)
                copy.state = team.link.state
                copy.log = team.link.log
                copy.ceo = team.link.ceo
                copy.ownerRead = team.link.ownerRead
                links.update(linkID) { $0 = copy }
            }
            for (panelID, wait) in team.waits { links.setWait(wait, forPanel: panelID) }
        }
        return model
    }
}

/// A team made for a render: its link, what each member is doing, and its members' terminals in
/// joining order, which gives each its color. Times are of the day the render runs, so rows show
/// a time and threads say "Today".
@MainActor
struct HubRenderTeam {
    var link: SessionLink
    var waits: [UUID: SessionLinkWait] = [:]
    /// The members' terminals, in joining order.
    let panels: [UUID]
    private let ids = Counter()

    /// Hands out message references of the form the app uses, in order.
    private final class Counter {
        private var next = 0
        func make() -> String {
            next += 1
            return String(format: "%012x", next)
        }
    }

    /// How far what the person wrote went.
    enum Delivery {
        /// Every recipient has it.
        case sent
        /// Waiting for every recipient.
        case queued
        /// Being typed into every recipient's prompt: what the app calls "Sending".
        case sending
        /// These recipients have it, by their place in the team; the others wait.
        case sentBy([Int])
        /// These have it; in this one's prompt it sits typed and not submitted, for this reason.
    }

    /// - Parameters:
    ///   - members: Name, role and provider of each member, in joining order.
    ///   - ceo: The place of the member that reports to the person, nil for none.
    init(members: [(name: String, role: String, provider: SessionProvider)], brief: String, ceo: Int?) {
        panels = members.map { _ in UUID() }
        link = SessionLink(
            workspaceID: UUID(),
            members: zip(panels, members).map { SessionLinkMember(panelID: $0, sessionID: nil, provider: $1.provider, name: $1.name, role: $1.role) },
            brief: brief,
            createdAt: Self.at("13:30")
        )
        if let ceo { link.setCEO(panels[ceo]) }
    }

    /// A moment of today, from "14:32" or "14:32:20".
    static func at(_ time: String) -> Date {
        let parts = time.split(separator: ":").compactMap { Int($0) }
        return Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: parts.count > 2 ? parts[2] : 0, of: Date()) ?? Date()
    }

    /// A member writes to another one; it arrived.
    mutating func say(_ from: Int, to: Int, _ text: String, at time: String) {
        arrived((try? link.send(from: panels[from], to: link.members[to].name, text: text, now: Self.at(time), makeID: ids.make)) ?? [], at: time)
    }

    /// A member writes to every other member; it arrived.
    mutating func sayToAll(_ from: Int, _ text: String, at time: String) {
        arrived((try? link.send(from: panels[from], to: SessionLink.everyone, text: text, now: Self.at(time), makeID: ids.make)) ?? [], at: time)
    }

    /// A member writes to several members by name; it arrived. The app has no call for this yet
    /// (`send` takes one name or "all"), so the messages are made here the way `send` makes them.
    mutating func sayToGroup(_ from: Int, to: [Int], _ text: String, at time: String) {
        let date = Self.at(time)
        var messages: [SessionLinkMessage] = []
        for recipient in to {
            messages.append(SessionLinkMessage(
                id: ids.make(), kind: .message, from: panels[from], to: panels[recipient], text: text, createdAt: date,
                state: .sent(at: date), postID: messages.first?.postID, audience: to.map { panels[$0] }
            ))
        }
        link.log += messages
    }

    /// A member writes to the person.
    mutating func tellOwner(_ from: Int, _ text: String, at time: String) {
        _ = try? link.send(from: panels[from], to: SessionLink.ownerAddress, text: text, now: Self.at(time), makeID: ids.make)
    }

    /// The CEO writes to the person, in plain text as it does now.
    mutating func report(_ text: String, at time: String) {
        guard let ceo = link.ceo else { return }
        let date = Self.at(time)
        link.log.append(SessionLinkMessage(
            id: ids.make(), kind: .message, from: ceo, to: SessionLink.ownerID, text: text, createdAt: date, state: .sent(at: date),
            audience: [SessionLink.ownerID]
        ))
    }

    /// The person writes to some members from the hub.
    mutating func ownerSays(to recipients: [Int], _ text: String, at time: String, _ delivery: Delivery = .sent) {
        let date = Self.at(time)
        let panels = panels
        let sent = (try? link.sendFromOwner(to: recipients.map { panels[$0] }, text: text, now: date, makeID: ids.make)) ?? []
        func messages(for places: [Int]) -> [SessionLinkMessage] {
            sent.filter { message in places.contains { panels[$0] == message.to } }
        }
        switch delivery {
        case .sent:
            arrived(sent, at: time)
        case .queued:
            break
        case .sending:
            for message in sent { link.markAttempted(message.id, at: date) }
        case let .sentBy(places):
            arrived(messages(for: places), at: time)

        }
    }

    /// The person read the conversation of some members up to a moment.
    mutating func read(_ members: [Int], at time: String) {
        link.markRead(SessionLinkConversation(agents: Set(members.map { panels[$0] })), at: Self.at(time))
    }

    /// Marks messages submitted and received.
    private mutating func arrived(_ messages: [SessionLinkMessage], at time: String) {
        for message in messages {
            link.markSent(message.id, at: Self.at(time))
        }
    }

    // MARK: The mock-up's team

    /// The team of the mock-up: a CEO and four members, three of them working, with every
    /// conversation its chat list shows and the two its other artboards open.
    /// - Parameter answering: False for the chat list and the group (14:32, the report just
    ///   came); true for the CEO's line (14:40, the person's answer is on its way).
    static func mockup(answering: Bool = false) -> HubRenderTeam {
        var team = HubRenderTeam(members: [
            ("CEO", "Plans, assigns, reports to you", .claude),
            ("Backend", "API and database", .codex),
            ("Frontend", "Invoices page and download dialog", .claude),
            ("Tests", "Writes and runs the tests", .claude),
            ("Review", "Reviews before merge", .codex),
        ], brief: "Build the billing export: a CSV download from the invoices page, ISO dates, behind the exports flag.", ceo: 0)
        team.waits = [:]

        team.ownerSays(to: [0], "Build the billing export: a CSV download from the invoices page, ISO dates, behind the exports flag.", at: "13:31")
        team.say(0, to: 4, "Review export-api once Tests is green.", at: "13:52")
        team.sayToAll(0, "Plan v2 is in docs/plan.md. Backend first, then Frontend.", at: "14:05")
        team.ownerSays(to: [1], "Use the read-only replica for exports.", at: "14:08")
        team.sayToGroup(1, to: [2, 3], "Export endpoint is on branch export-api. GET /exports/{id}.csv streams the rows. 14 tests pass (pytest tests/export).", at: "14:12")
        team.sayToGroup(1, to: [2, 3], "Open point: the column order. Frontend decides.", at: "14:12:20")
        team.sayToGroup(2, to: [1, 3], "Order: date, customer, amount, currency, status. Spec in docs/export-columns.md.", at: "14:19")
        team.say(2, to: 1, "Order: date, customer, amount, currency, status.", at: "14:19:30")
        team.sayToGroup(3, to: [1, 2], "2 failures in test_export_dates: the timezone offset is dropped. Log: .runs/tests-0412.txt", at: "14:24")
        team.ownerSays(to: [1, 2, 3], "Use ISO 8601 with the offset everywhere.", at: "14:26")
        team.sayToGroup(1, to: [2, 3], "Done in 3f2a91c. Tests rerun asked.", at: "14:31")
        team.report("Frontend builds the download dialog. Tests fixes 2 date failures.\nDone: Export endpoint, branch export-api, 14 tests pass.\nNext: Review, then merge behind the exports flag.\nRisk: Large exports are not load tested yet.\nCSV only, or CSV and XLSX? XLSX adds about 1 h.", at: "14:32")
        if answering { team.ownerSays(to: [0], "CSV only.", at: "14:40", .sending) }

        // What the list marks: the report is new to the person, and Backend wrote to the group
        // after their last message there. Everything else is read.
        team.read([0], at: "13:31")
        team.read([1, 2, 3], at: "14:26")
        team.read([0, 1, 2, 3, 4], at: "14:05")
        team.read([1, 2], at: "14:19:30")
        team.read([1], at: "14:08")
        team.read([0, 4], at: "13:52")
        return team
    }

    // MARK: Teams for the states

    static let longWorkspace = "billing-export-and-invoice-reconciliation-2026-q4"

    /// Seven members with names at the 40 characters a name may have, long roles and long
    /// messages: one with a path that has no place to break, one past the lines a bubble shows.
    static func long() -> HubRenderTeam {
        var team = HubRenderTeam(members: [
            ("Chief executive of the billing programme", "Plans the work, assigns it, reviews every hand-over and reports to you twice a day", .claude),
            ("Backend and data pipelines for invoices", "Owns the export endpoint, the read replica and the migration of the invoices tables", .codex),
            ("Frontend download dialog and settings", "Invoices page, download dialog, empty and error states, keyboard access", .claude),
            ("Tests: integration and load nightly", "Writes and runs the tests", .claude),
            ("Review-and-release-coordination-2026-Q4", "Reviews before merge", .codex),
            ("Docs", "", .claude),
            ("Security.audit_01", "", .codex),
        ], brief: "Build the billing export.", ceo: 0)
        team.waits = [:]
        let path = "/Users/me/Projects/billing/services/export/internal/handlers/invoices_export_handler_with_streaming_test.go:412"
        let long = (1...16).map { "\($0). Checked the export of month \($0) against the ledger: totals match to the cent." }.joined(separator: "\n")

        team.ownerSays(to: [0], "Build the billing export: a CSV download from the invoices page, ISO dates, behind the exports flag, with a dry run on last quarter's data before anyone outside the team sees it.", at: "13:31")
        team.sayToAll(0, "Plan v2 is in docs/plan.md. Backend first, then Frontend, then Tests on the staging data set; Review signs off before the flag is turned on for anyone.", at: "14:05")
        team.sayToGroup(1, to: [2, 3], "Export endpoint is on branch export-api. The failing case is in \(path) and nowhere else.", at: "14:12")
        team.sayToGroup(2, to: [1, 3], long, at: "14:19")
        team.ownerSays(to: [1, 2, 3], "Use ISO 8601 with the offset everywhere, including the file name, the header row and the audit log entry that records who downloaded what.", at: "14:26")
        team.sayToGroup(3, to: [1, 2], "Supercalifragilisticexpialidocious_identifier_without_any_break_at_all_0123456789_abcdefghijklmnopqrstuvwxyz", at: "14:31")
        team.say(4, to: 5, "Docs: the export section needs the new column order.", at: "14:33")
        team.report("Frontend builds the download dialog while Tests reproduces the two date failures on the staging data set and Backend waits for the review of the migration.\nDone: Export endpoint, branch export-api, 14 tests pass; the read replica is wired and the dry run on last quarter's data matches the ledger.\nNext: Review, then merge behind the exports flag, then a second dry run with the largest customer.\nRisk: Large exports are not load tested yet and the largest customer has 4.2 million invoice lines.\nCSV only, or CSV and XLSX? XLSX adds about 1 h and a new dependency that Security has not looked at.", at: "14:40")
        team.read([1, 2, 3], at: "14:26")
        return team
    }

    /// Three members, nobody reporting to the person yet.
    /// - Parameter conversations: False for a team where nobody wrote anything yet.
    static func withoutCEO(conversations: Bool = true) -> HubRenderTeam {
        var team = HubRenderTeam(members: [
            ("Alpha", "Answers questions about numbers", .claude),
            ("Bravo", "", .codex),
            ("Charlie", "", .claude),
        ], brief: "", ceo: nil)
        guard conversations else { return team }
        team.say(0, to: 1, "What is 6 times 7?", at: "14:02")
        team.say(1, to: 0, "42.", at: "14:03")
        team.sayToAll(2, "I am done with the tables.", at: "14:10")
        team.tellOwner(1, "Alpha and I agree on 42. Do you want the proof?", at: "14:12")
        return team
    }

    /// The mock-up's team where two members wait on the person and counts grow wide: a row with
    /// a count and the mark at once, a count of two digits, one of three.
    static func unreadAgainstAttention() -> HubRenderTeam {
        var team = mockup()
        team.waits[team.panels[1]] = .notRunning
        team.waits[team.panels[4]] = .notRunning
        for minute in 41...52 { team.tellOwner(0, "Status \(minute - 40): still on track.", at: "14:\(minute)") }
        // Backend may write to the person: they wrote to it first, at 14:08.
        for second in 0..<128 { team.tellOwner(1, "Row \(second) exported.", at: "14:53:\(String(format: "%02d", second % 60))") }
        return team
    }

    /// The group after the person wrote three times: received by one of three; then by one with
    /// another's prompt holding it typed and not submitted; then waiting for all three, one of
    /// them on hold.
    static func partialDelivery() -> HubRenderTeam {
        var team = mockup()
        team.ownerSays(to: [1, 2, 3], "Rerun the export tests on the replica.", at: "14:34", .sentBy([1]))
        team.ownerSays(to: [1, 2, 3], "Then post the timing here.", at: "14:35", .sentBy([1]))
        team.waits[team.panels[3]] = .notRunning
        team.ownerSays(to: [1, 2, 3], "Stop when all three are green.", at: "14:36", .queued)
        return team
    }

    /// Two agents talk; the person then writes in their conversation for the first time.
    static func joined() -> HubRenderTeam {
        var team = mockup()
        team.ownerSays(to: [1, 2], "Keep the status column last.", at: "14:22")
        return team
    }
}
