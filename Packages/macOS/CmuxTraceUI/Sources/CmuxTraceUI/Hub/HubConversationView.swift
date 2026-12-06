import CmuxFoundation
import CmuxTrace
import SwiftUI

/// One conversation, as a messaging app shows it: who is in it, every message in a bubble with
/// day chips between days, and the person's own field to write to its agents. Their messages
/// sit on the right, the agents' on the left with each sender's name, role and color. Its
/// header leads to its members and holds the team's pause and the full-screen switch.
///
/// The thread draws its latest page of one row per post, and the page before it once its top is
/// in sight: opening a conversation of thousands of posts builds and reads one page,
/// and its rows are read once per change of the team or of the page, never at each redraw.
struct HubConversationView: View {
    let link: SessionLink
    let summary: HubConversationSummary
    /// The conversation's posts, oldest first.
    let posts: [SessionLinkPost]
    /// The team's events, its history's included: the thread says them as notices. Nil for
    /// the ones its log holds.
    var events: [SessionLinkMessage]?
    let waits: [UUID: SessionLinkWait]
    /// The one thing that needs the person, drawn under the header when there is one.
    let attention: LinkAttentionArea
    /// Why the last message could not be queued, nil when it was.
    let sendError: String?
    /// What the person is writing here. The hub keeps it in the window's model, so it outlasts
    /// this view, and clears it only once its message was accepted.
    @Binding var draft: String
    let back: () -> Void
    /// Sends the draft as it stands.
    let send: (String) -> Void
    let focusTerminal: (UUID) -> Void
    /// Opens a post's Message info: every recipient with its own delivery.
    var info: (SessionLinkPost) -> Void = { _ in }
    /// Opens the list of the conversation's members.
    var showMembers: () -> Void = {}
    /// Stops every delivery of the team until the person resumes.
    var pause: () -> Void = {}
    /// Lets the team's messages through again.
    var resume: () -> Void = {}
    /// Opens this conversation’s team record, including an ended team.
    var openFolder: () -> Void = {}
    /// Whether the field takes the keyboard now: the person just opened this conversation
    /// themselves.
    var takesKeyboard = false
    /// Tells the hub the field took the keyboard.
    var keyboardTaken: () -> Void = {}
    /// Tells the hub whether the field has the keyboard, each time that changes.
    var keyboardChanged: (Bool) -> Void = { _ in }
    /// What Escape in the field does: leave full screen there, nothing elsewhere.
    var escape: () -> Void = {}
    /// Opens another conversation, ready to type: the one of the members still there, from a
    /// conversation that lost one.
    var openConversation: (SessionLinkConversation) -> Void = { _ in }
    /// Whether Back shows: in the narrow hub. Beside the list there is nothing to go back to.
    var showsBack = true
    /// The full-screen switch, nil where the hub has none.
    var fullScreen: HubFullScreenSwitch?
    /// The team's revision (``TraceLinksModel/revision(of:)``): the thread's rows are read again
    /// only when it, or the posts, changed.
    var revision = 0
    /// Told once the thread is on screen: the end of the `hub.open` signpost.
    var appeared: () -> Void = {}

    /// How many posts of the thread show: its latest page, more each time its top is reached.
    @State private var shownCount = HubTranscript.pageSize
    /// The post to bring back to the top once earlier ones were added above it.
    @State private var anchorAfterGrowth: String?
    /// The thread's rows, kept between redraws.
    @State private var rows = HubTranscriptCache()
    /// Where the thread's foot was last drawn, kept beside the view's state: a scroll moves it
    /// at every frame and must redraw nothing.
    @State private var foot = HubThreadFoot()

    /// The name the thread's content goes by, for bringing its foot back in sight.
    private static let threadID = "hub-thread"
    /// The name of the thread's own room, which the foot's place is measured in.
    private static let threadSpace = "hub-thread-room"

    var body: some View {
        VStack(spacing: 0) {
            header
            LinkDivider()
            attention
            thread
            // A team that ended takes no message. Nor does a conversation that lost a member:
            // it is the conversation of those agents, and one of them is gone.
            if link.state != .ended {
                if summary.takesMessages {
                    HubComposer(
                        audience: summary.audience, draft: $draft, refusal: sendError, takesKeyboard: takesKeyboard,
                        keyboardTaken: keyboardTaken, keyboardChanged: keyboardChanged, escape: escape, send: { send(draft) }
                    )
                } else if let sentence = summary.leftSentence {
                    HubLeftBar(
                        sentence: sentence,
                        writeTitle: summary.conversationOfThoseLeft.map { _ in
                            String.localizedStringWithFormat(String(localized: "trace.hub.composerPlaceholder", defaultValue: "Message %@", bundle: .module), summary.audience)
                        },
                        write: { summary.conversationOfThoseLeft.map(openConversation) }
                    )
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    // MARK: Header

    /// Back in the narrow hub, then who is in the conversation (which opens its members), then
    /// Copy, More (the members, each one's terminal, the team's pause) and full screen.
    private var header: some View {
        HStack(spacing: 2) {
            if showsBack {
                HubBackButton(help: String(localized: "trace.hub.back", defaultValue: "Back to conversations", bundle: .module), action: back)
            }
            Button(action: showMembers) {
                HStack(spacing: 8) {
                    // The title names them already.
                    avatars
                        .accessibilityHidden(true)
                    // Two lines in the design's line boxes, 1.4 times their text.
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 6) {
                            Text(summary.title)
                                .cmuxFont(size: 13, weight: .bold)
                                .foregroundStyle(Color.traceText)
                                .lineLimit(1)
                            if summary.members.count == 1, let role = summary.members.first?.roleWord {
                                HubRoleTag(word: role)
                            }
                            if summary.isCEOLine {
                                HubPinMark()
                            }
                        }
                        .frame(height: HubThreadMetrics.textLine)
                        HubCaptionLine(summary: summary, link: link, waits: waits)
                            .frame(height: HubThreadMetrics.captionLine)
                    }
                }
            }
            .buttonStyle(HubHeaderTitleButtonStyle())
            .help(String(localized: "trace.link.membersTitle", defaultValue: "Members", bundle: .module))
            .accessibilityLabel(summary.title)
            .accessibilityHint(String(localized: "trace.hub.showMembers", defaultValue: "Shows the members", bundle: .module))
            Spacer(minLength: 6)
            // The whole conversation as Markdown, one click (item 58).
            HubCopyConversationButton { HubConversationCopy.markdown(of: posts, in: link) }
            HubMenuButton(help: String(localized: "trace.dashboard.more", defaultValue: "More", bundle: .module)) {
                Button(String(localized: "trace.hub.openTeamFolder", defaultValue: "Open team folder", bundle: .module), action: openFolder)
                Button(String(localized: "trace.link.membersTitle", defaultValue: "Members", bundle: .module), action: showMembers)
                Divider()
                // A member that left has no terminal of the team's any more.
                ForEach(summary.currentMembers) { member in
                    Button(String.localizedStringWithFormat(String(localized: "trace.hub.openTerminalOf", defaultValue: "Open %@’s terminal", bundle: .module), member.member.name)) {
                        focusTerminal(member.member.panelID)
                    }
                }
                // The pause is the whole team's, in whichever conversation it is asked.
                switch link.state {
                case .active:
                    Section(String(localized: "trace.hub.wholeTeam", defaultValue: "Whole team", bundle: .module)) {
                        Button(String(localized: "trace.link.pause", defaultValue: "Pause messages", bundle: .module), action: pause)
                    }
                case .paused:
                    Section(String(localized: "trace.hub.wholeTeam", defaultValue: "Whole team", bundle: .module)) {
                        Button(String(localized: "trace.link.resume", defaultValue: "Resume messages", bundle: .module), action: resume)
                    }
                case .ended:
                    EmptyView()
                }
            }
            if let fullScreen {
                HubFullScreenButton(fullScreen: fullScreen)
            }
        }
        .padding(.leading, showsBack ? 6 : 10)
        .padding(.trailing, 12)
        .frame(height: LinkPanelHeaderMetrics.height)
    }

    /// One agent: its disc, a little larger. Several: their discs overlapped.
    @ViewBuilder
    private var avatars: some View {
        if summary.members.count == 1, let only = summary.members.first {
            HubAvatar(member: only, size: 30, saysWhoIsThere: true)
        } else {
            HubAvatarRow(members: summary.members)
        }
    }

    // MARK: Thread

    /// The thread, top down: its latest page of days, posts and notices, more pages each time
    /// its top comes into sight, then who is at work. Every row shown is built, so the thread's
    /// height is exact: it opens on its latest message and scrolls without a jump, and a page
    /// bounds what opening costs, however long the conversation behind it.
    private var thread: some View {
        let events = self.events ?? link.events
        let key = HubTranscriptCache.Key(
            revision: revision, count: posts.count, lastPostID: posts.last?.id, agentCount: summary.members.count, events: events.count,
            shown: shownCount
        )
        let transcript = rows.transcript(for: key) {
            HubTranscript.tail(
                of: posts, count: shownCount, agentCount: summary.members.count,
                notices: HubNotice.all(of: summary.conversation, events: events, in: link)
            )
        }
        return Group {
            if transcript.items.isEmpty {
                VStack(spacing: 6) {
                    Text(String(localized: "trace.hub.noMessages", defaultValue: "No messages yet", bundle: .module))
                        .cmuxFont(size: 13, weight: .medium)
                        .foregroundStyle(Color.traceText)
                    Text(emptyDetail)
                        .cmuxFont(size: 12)
                        .foregroundStyle(Color.traceSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onAppear(perform: appeared)
            } else {
                GeometryReader { viewport in
                    ScrollViewReader { scroll in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                if transcript.hasEarlier {
                                    Button(String(localized: "trace.hub.showEarlier", defaultValue: "Show earlier messages", bundle: .module)) {
                                        showEarlier(than: transcript)
                                    }
                                    .buttonStyle(HubTextButtonStyle())
                                    .frame(maxWidth: .infinity)
                                    .padding(.top, 10)
                                }
                                HubTranscriptRows(transcript: transcript, key: key, members: summary.members, link: link, info: info)
                                    .equatable()
                                HubWorkingLine(summary: summary, waits: waits)
                            }
                            .padding(.horizontal, 12)
                            .padding(.top, 4)
                            .padding(.bottom, 14)
                            // A short thread starts under the header, as the first messages of
                            // any conversation do; the bottom anchor alone would hang it above
                            // the field.
                            .frame(minHeight: viewport.size.height, alignment: .top)
                            .id(Self.threadID)
                            // Where its foot is in the thread's room, noted at each scroll and each
                            // change of its content: a message that arrives while he is at the
                            // bottom keeps him there; scrolled up himself, nothing moves him. Its
                            // top in sight brings the page before it.
                            .background {
                                GeometryReader { content in
                                    let frame = content.frame(in: .named(Self.threadSpace))
                                    Color.clear
                                        .onAppear {
                                            foot.y = frame.maxY
                                            foot.height = frame.height
                                            appeared()
                                        }
                                        .onChange(of: CGSize(width: frame.maxY, height: frame.height)) { _, size in
                                            if foot.note(y: size.width, height: size.height, room: viewport.size.height) {
                                                scroll.scrollTo(Self.threadID, anchor: .bottom)
                                            }
                                            // The person scrolled to the top of a thread taller than its room.
                                            if transcript.hasEarlier, !foot.follows, size.width - size.height >= -HubThreadFoot.bottomSlack {
                                                showEarlier(than: transcript)
                                            }
                                        }
                                }
                            }
                        }
                        .coordinateSpace(.named(Self.threadSpace))
                        // It opens on its latest message.
                        .defaultScrollAnchor(.bottom)
                        .onChange(of: shownCount) { _, _ in
                            guard let anchor = anchorAfterGrowth else { return }
                            anchorAfterGrowth = nil
                            scroll.scrollTo(HubTranscript.Item.anchor(ofPost: anchor), anchor: .top)
                        }
                        // The room of the thread changed (the area under the header came or
                        // went, the window was resized): a thread that showed its latest
                        // message still shows it. One the person scrolled up stays where
                        // they read.
                        .onChange(of: viewport.size.height) { _, _ in
                            guard foot.follows else { return }
                            scroll.scrollTo(Self.threadID, anchor: .bottom)
                        }
                        // His own message: the end, wherever he was, as in every chat.
                        .onChange(of: posts.last?.id) { _, _ in
                            guard let last = posts.last else { return }
                            if last.author == .owner { foot.follows = true }
                            guard foot.follows else { return }
                            scroll.scrollTo(Self.threadID, anchor: .bottom)
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    /// Adds the page before what the thread shows, and keeps the post that was first in place
    /// once it is in. Asked again before that page is in, it does nothing.
    private func showEarlier(than transcript: HubTranscript) {
        guard anchorAfterGrowth == nil, let first = transcript.posts.first else { return }
        anchorAfterGrowth = first.id
        shownCount += HubTranscript.pageSize
    }

    private var emptyDetail: String {
        String.localizedStringWithFormat(
            String(localized: "trace.hub.emptyConversation", defaultValue: "What you write here goes to %@.", bundle: .module),
            summary.audience
        )
    }
}

/// The rows of the page a thread shows. Equatable on the key its transcript was read at, so a
/// redraw of the conversation for anything else (a member's state, a keystroke in the field)
/// walks none of its rows.
struct HubTranscriptRows: View, Equatable {
    let transcript: HubTranscript
    let key: HubTranscriptCache.Key
    /// The conversation's agents.
    let members: [HubMember]
    let link: SessionLink
    var info: (SessionLinkPost) -> Void = { _ in }

    nonisolated static func == (lhs: HubTranscriptRows, rhs: HubTranscriptRows) -> Bool {
        lhs.key == rhs.key && lhs.members == rhs.members && lhs.link.state == rhs.link.state && lhs.link.members == rhs.link.members
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(transcript.items) { item in
                switch item {
                case let .day(date):
                    HubDayChip(date: date)
                        .padding(.top, 14)
                        .padding(.bottom, 4)
                case .joined:
                    HubNoticeLine(text: String(localized: "trace.hub.youJoined", defaultValue: "You joined the conversation", bundle: .module))
                        .padding(.top, 10)
                case let .notice(notice):
                    HubNoticeLine(text: HubNotice.line(notice.words, time: notice.at.formatted(.dateTime.hour().minute())))
                        .help(notice.at.formatted(date: .abbreviated, time: .shortened))
                        .padding(.top, 10)
                case let .message(message):
                    row(message)
                        // Each post has a place of its own to come back to.
                        .id(item.id)
                }
            }
        }
    }

    /// A post's row, with its author looked up among the conversation's agents, else the team.
    private func row(_ message: HubTranscriptMessage) -> some View {
        var author: HubMember?
        var namesAuthor = false
        if case let .member(panelID) = message.post.author {
            author = members.first { $0.member.panelID == panelID } ?? HubMember.of(panelID, in: link)
            // In the person's own line with one agent, the header says who answers.
            namesAuthor = members.count != 1 || !members.contains { $0.member.panelID == panelID }
        }
        return HubMessageRow(message: message, author: author, namesAuthor: namesAuthor, link: link, info: info)
            .equatable()
    }
}

/// The thread's rows as last read, by what they were read from: read again only when that
/// changed. A plain object kept in the view's state, so keeping it redraws nothing.
@MainActor
final class HubTranscriptCache {
    /// What a transcript is read from, short of the posts themselves.
    struct Key: Equatable, Sendable {
        var revision: Int
        var count: Int
        var lastPostID: String?
        var agentCount: Int
        var events: Int
        /// How many of the latest posts the page holds.
        var shown: Int
    }

    private var key: Key?
    private var transcript = HubTranscript(posts: [], agentCount: 0)

    /// The transcript read at `key`, read now by `read` when it was read at another.
    func transcript(for key: Key, read: () -> HubTranscript) -> HubTranscript {
        guard key != self.key else { return transcript }
        transcript = HubSignposts().transcript(read)
        self.key = key
        return transcript
    }
}

/// The line under a conversation's title: one agent's role or what it does now, or how many are
/// in it and how many work. It reads what the app tells live of each member itself, so the
/// app's polls redraw this line alone.
struct HubCaptionLine: View {
    let summary: HubConversationSummary
    let link: SessionLink
    let waits: [UUID: SessionLinkWait]

    @Environment(\.hubLive) private var live

    var body: some View {
        switch summary.caption(waits: waits, activity: live.activity) {
        case let .state(wait):
            HubMemberStateLabel(state: captionState(wait), size: 11, restTint: .traceTertiary)
        case let .words(wordings):
            // The fullest wording that fits; the last one is cut if even it does not.
            ViewThatFits(in: .horizontal) {
                ForEach(wordings, id: \.self) { wording in
                    captionText(wording)
                }
                captionText(wordings.last ?? "")
                    .truncationMode(.tail)
            }
        }
    }

    private func captionText(_ text: String) -> some View {
        Text(text)
            .cmuxFont(size: 11)
            .foregroundStyle(Color.traceTertiary)
            .lineLimit(1)
    }

    /// The state under the title of a conversation with one agent and no role: what the app
    /// tells of it live, else what its screen shows.
    private func captionState(_ wait: SessionLinkWait?) -> HubMemberState {
        guard let only = summary.members.first else { return HubMemberState(wait: wait) }
        return live.state(of: only, waits: waits, in: link)
    }
}

/// The header's title as a control: who is in the conversation, lit under the pointer because
/// it opens the members.
private struct HubHeaderTitleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HubHeaderTitleButtonBody(configuration: configuration)
    }
}

/// Renders a ``HubHeaderTitleButtonStyle`` button, tracking hover.
private struct HubHeaderTitleButtonBody: View {
    let configuration: ButtonStyle.Configuration

    @State private var isHovering = false

    var body: some View {
        configuration.label
            // The lit area is wider than the discs and the title, and sits 8 pt from Back.
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous)
                    .fill(isHovering ? Color.traceControl : Color.clear)
            )
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
    }
}

/// Where a thread's foot was last drawn in its room, in points from the room's top. A plain
/// object: the thread writes it at every scroll, and nothing is redrawn for it.
@MainActor
final class HubThreadFoot {
    var y: CGFloat = 0
    /// The thread's content height when its foot was last noted, in points.
    var height: CGFloat = 0
    /// Whether the thread follows its end: true while he is at the bottom; false only once he
    /// scrolls up himself (7 Oct 17:22). A change of layout never sets it false.
    var follows = true

    /// Points of slack at the bottom that still count as being there.
    static let bottomSlack: CGFloat = 4

    /// Whether the thread showed its end in a room of some height: its foot was at the room's
    /// own, or above it for a thread shorter than the room.
    func wasInSight(inRoomOf height: CGFloat) -> Bool {
        y <= height + Self.bottomSlack
    }

    /// Notes where the foot is. With the content as tall as before, the foot moved because he
    /// scrolled: he follows the end again once back at the bottom, and stops when he leaves it.
    /// With the content taller or shorter (a message, a row drawn for the first time), it is
    /// layout: the following stays as it was.
    /// - Returns: Whether the thread should be brought to its end now.
    func note(y: CGFloat, height: CGFloat, room: CGFloat) -> Bool {
        let resized = abs(height - self.height) > 0.5
        self.y = y
        self.height = height
        if resized { return follows }
        follows = wasInSight(inRoomOf: room)
        return false
    }
}

/// Where the field would be, in a conversation that lost a member: why nothing more is written
/// here, and the way to the members still there.
struct HubLeftBar: View {
    /// "Tests left the team."
    let sentence: String
    /// "Message Backend and Frontend"; nil when nobody of the conversation is left.
    var writeTitle: String?
    /// Opens the conversation of the members still there.
    var write: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            LinkDivider()
            VStack(spacing: 4) {
                Text(sentence + " " + String(localized: "trace.hub.conversationClosed", defaultValue: "This conversation is closed.", bundle: .module))
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let writeTitle {
                    // By name where the names fit on the line, else without them.
                    ViewThatFits(in: .horizontal) {
                        Button(writeTitle, action: write)
                        Button(String(localized: "trace.hub.messageTheOthers", defaultValue: "Message the others", bundle: .module), action: write)
                    }
                    .buttonStyle(HubTextButtonStyle())
                    .accessibilityLabel(writeTitle)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
        }
    }
}
