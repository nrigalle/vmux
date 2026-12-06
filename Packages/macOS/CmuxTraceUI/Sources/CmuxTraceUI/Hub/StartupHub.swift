public import CmuxTrace
import CmuxFoundation
public import SwiftUI

/// The hub beside the terminals, a chat app in the manner of WhatsApp (plan point 6): one list
/// of every conversation of every team, current and past, each team under its name with its
/// CEO's line pinned first; then a conversation, each sender by name, role and color, where the
/// person writes to its agents. The CEO's line opens by default. Narrow, the hub shows the list
/// or one chat; wide, both side by side. Full screen, both side by side take the whole terminal
/// area, which the app stops drawing (``TraceSettings/isHubFullScreen``), until the same button or
/// Escape closes it. Details opens the team's page over the terminals. Out of full screen the
/// terminals stay usable: the hub never floats over them.
///
/// The hub belongs to the workspace the person is in, whose team heads its list: its width is
/// theirs to drag, and the switch at the right end of the window's title bar hides it there
/// without ending anything.
public struct StartupHub: View {
    /// What covers the open conversation for a moment.
    enum Page: Equatable {
        /// The conversation's members.
        case members
        /// A post, whole, with each recipient's delivery.
        case message(postID: String)
    }

    private let model: TraceSidebarModel
    /// The hub's own team: its workspace's, at the head of the list.
    private let linkID: UUID
    private let showsHideButton: Bool
    private let deliverNow: () -> Void
    private let focusTerminal: (UUID) -> Void
    /// What the app tells the hub live: each member's session and what the app can fix.
    private let live: HubLive
    /// The host's first-click marker for header controls, nil for none.
    private var firstClickMarker: AnyView?

    /// Which conversation is open and what the person writes in it live in the window's model:
    /// they outlast this view. The team shown when it is another one, the page that covers the
    /// conversation, and who is owed the keyboard, do not.
    @State private var navigation: HubNavigation
    /// Each team's part of the list, kept between redraws and built again only when the team
    /// changed.
    @State private var homes = HubHomeCache()
    /// The widest the host's window lets the hub show; the width the person set is kept.
    @Environment(\.hubMaximumWidth) private var maximumWidth

    /// The hub's width on screen: the one the person set, within what the window leaves.
    private var shownWidth: CGFloat {
        CGFloat(TraceSettings.shownLinkPanelWidth(model.linkPanelWidth, maximum: maximumWidth.map(Double.init)))
    }
    @State private var isConfirmingEnd = false
    @State private var folderProblem: String?
    /// Why the message last written in a conversation was refused, by team and conversation,
    /// shown above its field until the person changes the text or tries again.
    @State private var refusals: [String: String] = [:]

    /// Connects the hub’s saved team, plain hook facts and explicit host operations.
    public init(
        model: TraceSidebarModel,
        linkID: UUID,
        showsHideButton: Bool = false,
        deliverNow: @escaping () -> Void = {},
        memberActivity: @escaping @MainActor (UUID) -> HubMemberActivity? = { _ in nil },
        recover: (@MainActor (_ action: HubRecoveryAction, _ panelID: UUID, _ linkID: UUID) -> String?)? = nil,
        firstClickMarker: AnyView? = nil,
        focusTerminal: @escaping (UUID) -> Void
    ) {
        self.init(
            model: model, linkID: linkID, navigation: HubNavigation(), showsHideButton: showsHideButton, deliverNow: deliverNow,
            live: HubLive(activity: memberActivity, recover: recover),
            focusTerminal: focusTerminal
        )
        self.firstClickMarker = firstClickMarker
    }

    /// Creates the hub over a navigation of the caller's, which then opens and closes its pages
    /// as the person would: for tests.
    init(
        model: TraceSidebarModel,
        linkID: UUID,
        navigation: HubNavigation,
        showsHideButton: Bool = false,
        deliverNow: @escaping () -> Void = {},
        live: HubLive = HubLive(),
        focusTerminal: @escaping (UUID) -> Void
    ) {
        self.model = model
        self.linkID = linkID
        self.showsHideButton = showsHideButton
        self.deliverNow = deliverNow
        self.live = live
        self.focusTerminal = focusTerminal
        _navigation = State(initialValue: navigation)
    }

    public var body: some View {
        Group {
            // The hub's own team may have ended: it still holds the list of every chat.
            if let link = model.links.team(linkID) {
                content(link)
            }
        }
        // Full screen, the whole area the host gives it; else the width the person set.
        .frame(width: isFullScreen ? nil : shownWidth)
        .frame(maxWidth: isFullScreen ? .infinity : nil, maxHeight: .infinity)

        .background(Color.traceSurface)
        // Full screen, the hub holds the keyboard over the terminals it covers, as the Details
        // page does: nothing typed reaches them, and Escape leaves full screen.
        .background {
            if isFullScreen {
                HubKeyboardHolder(holds: true, takesBack: true, escape: leaveFullScreen)
            }
        }
        .onExitCommand(perform: isFullScreen ? { leaveFullScreen() } : nil)
        .overlay(alignment: .leading) {
            // No fixed cap (item 57): the drag goes as far as the host's window allows.
            if !isFullScreen {
                LinkPanelEdge(
                    width: shownWidth,
                    range: CGFloat(TraceSettings.linkPanelWidthRange.lowerBound)...max(
                        CGFloat(TraceSettings.linkPanelWidthRange.lowerBound), maximumWidth ?? .greatestFiniteMagnitude
                    ),
                    resize: { model.linkPanelWidth = $0 },
                    reset: { model.linkPanelWidth = TraceSettings.defaultLinkPanelWidth }
                )
            }
        }
        .cmuxFontMagnificationEnvironment()
        .environment(\.hubLive, live)
        .environment(\.hubFirstClickMarker, firstClickMarker)
        // A page belongs to the conversation it was opened from.
        .onChange(of: openChatKey) { _, _ in navigation.conversationChanged() }
        .onAppear(perform: openTheCEOLineOnce)
        .alert(folderProblem ?? "", isPresented: Binding(
            get: { folderProblem != nil }, set: { if !$0 { folderProblem = nil } }
        )) {}
    }

    // MARK: Layout

    /// The list and the open chat side by side full screen or when the hub is wide enough;
    /// else one of them.
    @ViewBuilder
    private func content(_ link: SessionLink) -> some View {
        let chat = openChat
        if isFullScreen || shownWidth >= HubLayout.sideBySideWidth {
            HStack(spacing: 0) {
                listPane(link, selected: chat.map { HubChatSelection(teamID: $0.team.id, conversationID: $0.conversation.id) })
                    .frame(width: HubLayout.listWidth)
                Rectangle().fill(Color.traceSeparator).frame(width: 1)
                if let chat {
                    conversationPane(chat.conversation, in: chat.team, showsBack: false)
                } else {
                    HubNoChatPlaceholder()
                }
            }
        } else if let chat {
            conversationPane(chat.conversation, in: chat.team, showsBack: true)
        } else {
            listPane(link, selected: nil)
        }
    }

    /// The chat on screen: the team the person opened one of (the hub's own unless they chose
    /// another) and its open conversation; nil for the list.
    private var openChat: (team: SessionLink, conversation: SessionLinkConversation)? {
        let teamID = navigation.shownTeam ?? linkID
        guard let conversation = model.hubConversations[teamID], let team = model.links.team(teamID) else { return nil }
        return (team, conversation)
    }

    /// What tells one open chat from another.
    private var openChatKey: String {
        let teamID = navigation.shownTeam ?? linkID
        return teamID.uuidString + "/" + (model.hubConversations[teamID]?.id ?? "")
    }

    /// The hub's header, what needs the person, the list of every team's conversations, and
    /// the quiet line on what the team costs.
    private func listPane(_ link: SessionLink, selected: HubChatSelection?) -> some View {
        VStack(spacing: 0) {
            // No line under the list's header: the pinned row starts where the header ends.
            header(link)
            attention(link)
            HubChatList(sections: sections(heading: link), selected: selected, open: open, openFolder: openTeamFolder)
            LinkFooter(cost: cost(of: link), messageDates: link.log.filter { !$0.isFromApp }.compactMap(\.sentAt))
        }
    }

    /// Every team in the list: the hub's own first, then the others at work, then those that
    /// ended, each group the latest written in first.
    private func sections(heading link: SessionLink) -> [HubChatSection] {
        let links = model.links
        let others = (links.links + links.pastTeams).filter { $0.id != link.id }
        let own = section(of: link)
        let rest = others.map(section(of:)).sorted { lhs, rhs in
            if lhs.isPast != rhs.isPast { return !lhs.isPast }
            return lhs.lastActivity > rhs.lastActivity
        }
        return [own] + rest
    }

    /// One team's part of the list, from the cache while the team did not change.
    private func section(of team: SessionLink) -> HubChatSection {
        let isOwn = team.id == linkID
        let revision = model.links.revision(of: team.id)
        let home = homes.home(of: team.id, revision: revision) {
            HubHome(link: team, chat: model.links.chat(of: team.id))
        }
        return HubChatSection(
            teamID: team.id, title: title(of: team), isPast: team.state == .ended, home: home,
            emptyWords: isOwn ? HubChatList.emptyWords(for: team) : nil
        )
    }

    /// A team's name in the list: its project name, else its workspace's, else its members'.
    private func title(of team: SessionLink) -> String {
        if let name = team.projectName, !name.isEmpty { return name }
        if let workspace = model.workspaces.first(where: { $0.id == team.workspaceID })?.title, !workspace.isEmpty { return workspace }
        return LinkPanelTitle.name(of: team)
    }

    // MARK: A conversation

    /// A conversation of a team, with what covers it for a moment.
    @ViewBuilder
    private func conversationPane(_ conversation: SessionLinkConversation, in team: SessionLink, showsBack: Bool) -> some View {
        let waits = model.links.waits
        let chat = model.links.chat(of: team.id)
        let posts = chat.posts(of: conversation)
        let summary = HubHome.summary(of: conversation, posts: posts, in: team)
        let page = shownPage(in: posts)
        let refusalKey = team.id.uuidString + "/" + conversation.id
        // The conversation stays in place under a page, so it is found where it was left:
        // same place in the thread, same text in the field.
        ZStack {
            HubConversationView(
                link: team,
                summary: summary,
                posts: posts,
                events: chat.events,
                waits: waits,
                attention: attention(team),
                sendError: refusals[refusalKey],
                draft: draft(in: conversation, of: team.id, refusalKey: refusalKey),
                back: {
                    navigation.leftConversation()
                    model.hubConversations[team.id] = nil
                    // Back always leads to the list, also from another team's chat, where the hub's
                    // own chat, left open in a wider view, would show instead.
                    model.hubConversations[linkID] = nil
                },
                send: { _ in send(in: conversation, of: team.id, refusalKey: refusalKey) },
                focusTerminal: openTerminal,
                info: { navigation.show(.message(postID: $0.id)) },
                showMembers: { navigation.show(.members) },
                pause: { update(team.id) { $0.pause(.byPerson) } },
                resume: { resume(team.id) },
                openFolder: { openTeamFolder(team.id) },
                takesKeyboard: navigation.keyboardRequest == conversation.id && page == nil,
                keyboardTaken: navigation.keyboardTaken,
                keyboardChanged: { navigation.fieldHasKeyboard = $0 },
                // Escape in the field leaves full screen too.
                escape: isFullScreen ? leaveFullScreen : {},
                openConversation: { open($0, in: team.id) },
                showsBack: showsBack,
                // Beside the list, the list's header holds the switch.
                fullScreen: showsBack ? fullScreenSwitch : nil,
                revision: model.links.revision(of: team.id),
                appeared: navigation.openEnded
            )
            // Another conversation is another view: its own place in its own thread.
            .id(refusalKey)
            .disabled(page != nil)
            .accessibilityHidden(page != nil)
            // Seen as soon as it is on screen, and again for whatever arrives while it is;
            // never while a page hides it. Read through its latest post: nothing is saved when
            // the mark is there already, and the save runs off the main thread.
            .task(id: "\(refusalKey) \(posts.last?.id ?? "") \(page == nil)") {
                guard page == nil, let last = posts.last else { return }
                model.links.markRead(conversation, in: team.id, through: last.createdAt)
            }
            cover(page, over: conversation, link: team, summary: summary, posts: posts, waits: waits)
        }
        // A page whose message is gone covers nothing: it is closed like any other.
        .onChange(of: page) { _, shown in
            if shown == nil, navigation.page != nil { navigation.closePage(over: conversation) }
        }
    }

    // MARK: Pages over a conversation

    /// The page that covers the conversation now. A message that is no longer among its posts
    /// covers nothing: the conversation shows instead.
    private func shownPage(in posts: [SessionLinkPost]) -> Page? {
        guard case let .message(postID)? = navigation.page else { return navigation.page }
        return posts.contains { $0.id == postID } ? navigation.page : nil
    }

    @ViewBuilder
    private func cover(
        _ page: Page?, over conversation: SessionLinkConversation, link: SessionLink, summary: HubConversationSummary,
        posts: [SessionLinkPost], waits: [UUID: SessionLinkWait]
    ) -> some View {
        switch page {
        case .members?:
            HubMembersView(
                link: link,
                members: summary.members,
                waits: waits,
                back: { navigation.closePage(over: conversation) },
                focusTerminal: openTerminal,
                message: { open(SessionLinkConversation(agents: [$0]), in: link.id) },
                staff: { act, panelID in
                    let refusal = HubMemberOperations.perform(
                        act, on: panelID, in: link.id, model: model.links, recover: live.recover(panelID, in: link.id)
                    )
                    if refusal == nil { deliverNow() }
                    return refusal
                }
            )
            .background(Color.traceSurface)
            .background(keyboardHolder(over: conversation))
        case let .message(postID)?:
            if let post = posts.first(where: { $0.id == postID }) {
                HubMessageInfo(
                    link: link,
                    post: post,
                    members: summary.members,
                    back: { navigation.closePage(over: conversation) }
                )
                .background(Color.traceSurface)
                .background(keyboardHolder(over: conversation))
                // Another message is another page.
                .id(postID)
            }
        case nil:
            EmptyView()
        }
    }

    /// What holds the keyboard behind a page while the page covers a field that had it. Escape
    /// leaves the page.
    private func keyboardHolder(over conversation: SessionLinkConversation) -> some View {
        HubKeyboardHolder(
            holds: navigation.pageHoldsKeyboard,
            changed: { navigation.pageHasKeyboard = $0 },
            escape: { navigation.closePage(over: conversation) }
        )
    }

    // MARK: What the hub asks of the model

    private func attention(_ link: SessionLink) -> LinkAttentionArea {
        LinkAttentionArea(
            link: link, waits: model.links.waits, storageError: model.links.storageError ?? model.links.historyError, focusTerminal: openTerminal,
            update: { change in update(link.id, change) }
        )
    }

    /// Shows a conversation because the person asked for it: its field takes the keyboard, so
    /// what they type next goes to the message and not to a terminal.
    private func open(_ conversation: SessionLinkConversation, in teamID: UUID) {
        navigation.personOpened(conversation, in: teamID == linkID ? nil : teamID)
        model.hubConversations[teamID] = conversation
    }

    /// The hub's first appearance with nothing open shows the person's line with the CEO, as a
    /// messaging app opens on its pinned chat. The keyboard stays where it was. Once only: back
    /// on the list, the hub stays there.
    private func openTheCEOLineOnce() {
        guard navigation.takeFirstAppearance(), navigation.shownTeam == nil, model.hubConversations[linkID] == nil,
              let ceoLine = model.links.link(linkID)?.ceoConversation else { return }
        model.hubConversations[linkID] = ceoLine
    }

    /// Whether the hub is full screen: the list and the chat over the whole terminal area.
    private var isFullScreen: Bool {
        model.settings.isHubFullScreen
    }

    /// The full-screen switch: on, the hub covers the terminals with the list and the chat side
    /// by side, and a Details page they had closes (two pages over the terminals would both
    /// want the keyboard); off, the terminals and the hub's own width are back.
    private var fullScreenSwitch: HubFullScreenSwitch {
        HubFullScreenSwitch(isOn: isFullScreen) {
            if !model.settings.isHubFullScreen, model.hubDetailsLinkID != nil { model.hubDetailsLinkID = nil }
            model.settings.isHubFullScreen.toggle()
        }
    }

    /// Back to the terminals and the hub's own width.
    private func leaveFullScreen() {
        if model.settings.isHubFullScreen { model.settings.isHubFullScreen = false }
    }

    /// The field of a conversation, bound to its draft in the model.
    private func draft(in conversation: SessionLinkConversation, of teamID: UUID, refusalKey: String) -> Binding<String> {
        let drafts = HubDrafts(model: model, linkID: teamID)
        return Binding(
            get: { drafts.text(in: conversation) },
            set: { text in
                guard text != drafts.text(in: conversation) else { return }
                drafts.setText(text, in: conversation)
                // The reason was about the text as it stood. Written only when there is one:
                // a keystroke must not redraw the hub.
                if refusals[refusalKey] != nil { refusals[refusalKey] = nil }
            }
        )
    }

    /// Queues what the person wrote for a conversation's agents and starts its delivery. A
    /// message that was refused stays in the field, with the reason above it.
    private func send(in conversation: SessionLinkConversation, of teamID: UUID, refusalKey: String) {
        switch HubDrafts(model: model, linkID: teamID).send(in: conversation) {
        case let .refused(refusal):
            refusals[refusalKey] = HubRefusal(error: refusal).sentence
        case .submitted:
            refusals[refusalKey] = nil
            deliverNow()
        }
    }

    /// Lets a team's messages through again, at once.
    private func resume(_ teamID: UUID) {
        update(teamID) { $0.resume() }
        deliverNow()
    }

    /// Whether the team's Details page covers the terminals now.
    var isShowingDetails: Bool {
        model.hubDetailsLink?.id == linkID
    }

    /// Opens the team's Details page over the terminals, or closes it when it already shows
    /// this team. Full screen would hide the page, so it ends first.
    func toggleDetails() {
        leaveFullScreen()
        model.hubDetailsLinkID = isShowingDetails ? nil : linkID
    }

    /// Brings a member's terminal forward. A Details page or a full-screen hub over the
    /// terminals would hide it, so they close first.
    func openTerminal(_ panelID: UUID) {
        leaveFullScreen()
        if model.hubDetailsLinkID != nil { model.hubDetailsLinkID = nil }
        focusTerminal(panelID)
    }

    /// What the members' sessions cost so far at API prices; nil while none of them is indexed.
    private func cost(of link: SessionLink) -> PricedCost? {
        var total: PricedCost?
        for member in link.currentMembers {
            guard let session = model.sessions.session(onSurface: member.panelID) else { continue }
            var sum = total ?? .zero
            sum.add(session.usage.cost)
            total = sum
        }
        return total
    }

    /// Changes a team the hub shows.
    private func update(_ teamID: UUID, _ change: @escaping (inout SessionLink) -> Void) {
        model.links.update(teamID, change)
    }

    /// Opens the kept record, showing a folder failure without losing the current chat.
    private func openTeamFolder(_ id: UUID) {
        do { try HubTeamFolderAction(links: model.links).open(id) }
        catch { folderProblem = error.localizedDescription }
    }

    // MARK: Home header

    /// The team's name over one line on what it is doing, then New message, Details, More
    /// (pause or resume, end) and full screen; Hide only where the title bar's switch is missing.
    private func header(_ link: SessionLink) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                LinkPanelTitle(
                    link: link,
                    links: model.selectedWorkspaceLinks,
                    title: model.workspaces.first { $0.id == link.workspaceID }?.title,
                    choose: model.showLink
                )
                .frame(height: LinkPanelHeaderMetrics.titleLine)
                HubTeamSummaryLine(link: link, waits: model.links.waits)
                    .frame(height: LinkPanelHeaderMetrics.captionLine)
            }
            // The title takes all the room the buttons leave, 8 pt before the first of them.
            .frame(maxWidth: .infinity, alignment: .leading)
            if link.state != .ended {
                HubMenuButton(systemImage: "square.and.pencil", help: String(localized: "trace.hub.newMessage", defaultValue: "New message", bundle: .module)) {
                    ForEach(HubWriteTargets.all(in: link), id: \.conversation.id) { target in
                        Button(target.title) { open(target.conversation, in: link.id) }
                    }
                }
            }
            Button(String(localized: "trace.link.details", defaultValue: "Details", bundle: .module), action: toggleDetails)
                .buttonStyle(HubHeaderButtonStyle(isOn: isShowingDetails))
                .hubFirstClick()
                .help(isShowingDetails
                    ? String(localized: "trace.hub.hideDetails", defaultValue: "Back to the terminals", bundle: .module)
                    : String(localized: "trace.hub.showDetails", defaultValue: "The team’s members, roles and reporting lines", bundle: .module))
            HubMenuButton(help: String(localized: "trace.dashboard.more", defaultValue: "More", bundle: .module)) {
                Button(String(localized: "trace.hub.openTeamFolder", defaultValue: "Open team folder", bundle: .module)) { openTeamFolder(link.id) }
                Divider()
                switch link.state {
                case .active:
                    Button(String(localized: "trace.link.pause", defaultValue: "Pause messages", bundle: .module)) {
                        update(link.id) { $0.pause(.byPerson) }
                    }
                    Divider()
                case .paused:
                    Button(String(localized: "trace.link.resume", defaultValue: "Resume messages", bundle: .module)) { resume(link.id) }
                    Divider()
                case .ended:
                    EmptyView()
                }
                Button(String(localized: "trace.link.end", defaultValue: "End team", bundle: .module), role: .destructive) {
                    isConfirmingEnd = true
                }
                .disabled(link.state == .ended)
            }
            HubFullScreenButton(fullScreen: fullScreenSwitch)
            if showsHideButton {
                TraceIconButton(
                    systemImage: "sidebar.right",
                    help: String(localized: "trace.link.panelHide", defaultValue: "Hide Startup Hub (⌃⌘L)", bundle: .module),
                    size: LinkPanelHeaderMetrics.hideButtonSize
                ) {
                    model.toggleLinkPanel()
                }
                .hubFirstClick()
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, showsHideButton ? LinkPanelHeaderMetrics.hideButtonTrailingInset : 12)
        .frame(height: LinkPanelHeaderMetrics.height)
        .confirmationDialog(
            String(localized: "trace.link.endTitle", defaultValue: "End this team?", bundle: .module),
            isPresented: $isConfirmingEnd
        ) {
            Button(String(localized: "trace.link.end", defaultValue: "End team", bundle: .module), role: .destructive) {
                update(link.id) { $0.end() }
            }
        } message: {
            Text(String(localized: "trace.link.endedExplanation", defaultValue: "No more messages will be delivered. Sessions remain open.", bundle: .module))
        }
    }
}

/// Each team's part of the chat list as last built, by team, with the revision it was built at:
/// built again only when the team changed. A plain object kept in the hub's state, so keeping it
/// redraws nothing.
@MainActor
final class HubHomeCache {
    private var homes: [UUID: (revision: Int, home: HubHome)] = [:]

    /// The home of a team at `revision`, built now by `build` when it was built at another.
    func home(of teamID: UUID, revision: Int, build: () -> HubHome) -> HubHome {
        if let kept = homes[teamID], kept.revision == revision { return kept.home }
        let home = build()
        homes[teamID] = (revision, home)
        return home
    }
}

/// Whom a new message can go to, as the pencil's menu lists them.
struct HubWriteTargets {
    let title: String
    let conversation: SessionLinkConversation

    /// The whole team as it is now, then each of its members alone. A member that left is
    /// nobody to write to.
    static func all(in link: SessionLink) -> [HubWriteTargets] {
        let current = link.currentMembers
        let everyone = SessionLinkConversation(agents: Set(current.map(\.panelID)))
        var targets = [HubWriteTargets(title: HubHome.title(of: everyone, members: HubHome.members(of: everyone, in: link), in: link), conversation: everyone)]
        for member in current where current.count > 1 {
            targets.append(HubWriteTargets(title: member.name, conversation: SessionLinkConversation(agents: [member.panelID])))
        }
        return targets
    }
}

/// The line under the hub's title. It reads what the app tells live of each member itself, so
/// the app's polls redraw this line alone, never the list.
private struct HubTeamSummaryLine: View {
    let link: SessionLink
    let waits: [UUID: SessionLinkWait]

    @Environment(\.hubLive) private var live

    var body: some View {
        LinkSummaryLine(summary: LinkSummary(link: link, waits: waits, activity: live.activity))
    }
}
