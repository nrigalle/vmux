// The two-pane layout and the selected row are adapted from ChatBubbles
// (https://github.com/halilozel1903/ChatBubbles, commit ae35828, Example/Mac/MacWorkspaceView.swift:
// the chats beside the open conversation, `ChatRow`); the rest is the approved hub list.
//
// MIT License
//
// Copyright (c) 2026 Halil Özel
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.

import CmuxFoundation
import CmuxTrace
import SwiftUI

/// Sizes of the hub's layouts, in points.
enum HubLayout {
    /// From this width on the hub shows the list and the open chat side by side; under it, one
    /// at a time.
    static let sideBySideWidth: CGFloat = 640
    /// The list's width beside the chat, as the ChatBubbles Mac example has it.
    static let listWidth: CGFloat = 300
}

/// Sizes of the approved chat list, in points. Its lines of text sit in boxes 1.35 times their
/// font size, as the design sets them, so rows keep the design's heights whatever the font draws.
enum HubHomeMetrics {
    /// Height of a conversation's row: the agreed plan's 64 (the design drew 60).
    static let rowHeight: CGFloat = 64
    /// From the panel's sides to a row, and from a row's sides to what it holds.
    static let inset: CGFloat = 8
    /// Side of the square that holds a row's discs.
    static let avatar: CGFloat = 40
    /// From the discs to the text.
    static let avatarGap: CGFloat = 12
    /// Line box of a row's title, 13 pt.
    static let titleLine: CGFloat = 17.5
    /// Line box of a preview or of the report line, 12 pt.
    static let previewLine: CGFloat = 16
    /// Height of the pinned row's last line: the unread count's.
    static let markLine: CGFloat = 18
    /// Between two lines of a row.
    static let lineGap: CGFloat = 2
}

/// One team in the chat list, as plain values: its name, whether it is the hub's own or one
/// that ended, and its conversations.
struct HubChatSection: Identifiable, Equatable {
    let teamID: UUID
    /// The team's project name, else its workspace's, else its members'.
    let title: String
    /// Whether the team ended: its conversations are read-only history.
    let isPast: Bool
    let home: HubHome
    /// What the list says when the team has no conversation yet; nil to say nothing.
    var emptyWords: String?

    var id: UUID { teamID }

    /// When anybody last wrote in the team, for the order of teams: the latest first.
    var lastActivity: Date {
        ([home.pinned].compactMap { $0 } + home.conversations).compactMap(\.last?.createdAt).max() ?? .distantPast
    }
}

/// The open chat, by team and conversation: what the list marks as selected beside the chat.
struct HubChatSelection: Equatable {
    let teamID: UUID
    let conversationID: String
}

/// The hub's list of every conversation of every team, current and past: each team under its
/// name, its CEO's line pinned first, then its conversations, the latest first. Each row says
/// who is in it, who spoke last and what the person has not read.
struct HubChatList: View {
    let sections: [HubChatSection]
    /// The chat open beside the list; nil in the narrow hub.
    var selected: HubChatSelection?
    let open: (SessionLinkConversation, UUID) -> Void
    var openFolder: ((UUID) -> Void)?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(sections) { section in
                    // One team alone needs no name over its conversations: the header says it.
                    if sections.count > 1 {
                        HubChatSectionHeader(title: section.title, isPast: section.isPast)
                            .contextMenu {
                                if let openFolder {
                                    Button(String(localized: "trace.hub.openTeamFolder", defaultValue: "Open team folder", bundle: .module)) { openFolder(section.teamID) }
                                }
                            }
                    }
                    if let pinned = section.home.pinned {
                        row(pinned, in: section, isPinned: true)
                    }
                    if !section.home.conversations.isEmpty {
                        // 8 pt above the line and 4 under it, the line 8 pt inside the rows' sides.
                        Rectangle()
                            .fill(Color.traceSeparator)
                            .frame(height: 1)
                            .padding(.horizontal, HubHomeMetrics.inset)
                            .padding(.top, 8)
                            .padding(.bottom, 4)
                        ForEach(section.home.conversations) { summary in
                            row(summary, in: section, isPinned: false)
                        }
                    } else if let words = section.emptyWords {
                        Text(words)
                            .cmuxFont(size: 12)
                            .foregroundStyle(Color.traceTertiary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 24)
                            .padding(.top, 28)
                    }
                }
            }
            .padding(.horizontal, HubHomeMetrics.inset)
            .padding(.bottom, 8)
        }
    }

    private func row(_ summary: HubConversationSummary, in section: HubChatSection, isPinned: Bool) -> some View {
        HubConversationRow(
            summary: summary, isPinned: isPinned,
            isSelected: selected == HubChatSelection(teamID: section.teamID, conversationID: summary.id)
        ) {
            open(summary.conversation, section.teamID)
        }
    }

    /// What the list says while a team has no conversation between members. A team of one has
    /// nobody to converse yet: its CEO hires them, and without a CEO somebody must be chosen.
    static func emptyWords(for link: SessionLink) -> String {
        let current = HubRoster.members(in: link)
        guard current.count == 1, let only = current.first else {
            return String(localized: "trace.hub.noConversations", defaultValue: "Conversations between the members appear here. Use the pencil to write to one.", bundle: .module)
        }
        guard link.ceo == only.panelID else {
            // The row above already asks who reports to the person.
            return String(localized: "trace.hub.aloneNoCEO", defaultValue: "A CEO hires the members the work needs. Their conversations appear here.", bundle: .module)
        }
        return String.localizedStringWithFormat(
            String(localized: "trace.hub.aloneCEOHires", defaultValue: "%@ hires the members the work needs. Their conversations appear here.", bundle: .module), only.name
        )
    }
}

/// A team's name over its conversations in the list, with "Ended" for a team that ended.
struct HubChatSectionHeader: View {
    let title: String
    let isPast: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .cmuxFont(size: 11, weight: .semibold)
                .foregroundStyle(Color.traceSecondary)
                .lineLimit(1)
            if isPast {
                HubRoleTag(word: String(localized: "trace.hub.teamEnded", defaultValue: "Ended", bundle: .module))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, HubHomeMetrics.inset)
        .padding(.top, 14)
        .padding(.bottom, 4)
        .accessibilityAddTraits(.isHeader)
    }
}

/// One conversation in the list: its members' discs, its name with the role of a line's one
/// agent, the last message with who sent it, when, and at most one mark for what the person
/// has not seen. Beside the open chat, the open one is lit.
struct HubConversationRow: View {
    let summary: HubConversationSummary
    /// The CEO's line: set apart on its own ground, with a pin.
    let isPinned: Bool
    /// Whether it is the chat open beside the list.
    var isSelected = false
    let open: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: HubHomeMetrics.avatarGap) {
                HubAvatarCluster(members: summary.members, isEveryone: summary.isEveryone, size: HubHomeMetrics.avatar)
                VStack(alignment: .leading, spacing: HubHomeMetrics.lineGap) {
                    titleLine
                    lastLine
                }
            }
            .padding(.horizontal, HubHomeMetrics.inset)
            // The pinned row is as tall as its lines ask, 12 pt above and below them.
            .padding(.vertical, isPinned ? 12 : 0)
            .frame(maxWidth: .infinity, minHeight: HubHomeMetrics.rowHeight, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(ground)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private var ground: Color {
        if isSelected { return Color.traceSelection }
        if isPinned { return Color.traceControl }
        return isHovered ? Color.traceHover.opacity(0.35) : Color.clear
    }

    /// The conversation's name with what marks it (how many are in Everyone, a line's role and
    /// the CEO's pin), then when it was last written in.
    private var titleLine: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Text(summary.title)
                    .cmuxFont(size: 13, weight: isPinned || isUnseen ? .bold : .semibold)
                    .foregroundStyle(Color.traceText)
                    .lineLimit(1)
                if summary.isEveryone {
                    Text(summary.rosterMembers.count, format: .number)
                        .cmuxFont(size: 11)
                        .foregroundStyle(Color.traceTertiary)
                        .accessibilityLabel(String.localizedStringWithFormat(String(localized: "trace.hub.membersCount", defaultValue: "%lld members", bundle: .module), Int64(summary.rosterMembers.count)))
                }
                if summary.members.count == 1, let role = summary.members.first?.roleWord {
                    HubRoleTag(word: role)
                }
                if isPinned {
                    HubPinMark()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let last = summary.last {
                Text(TraceFormat().shortDate(last.createdAt, now: Date()))
                    .cmuxFont(size: 11)
                    .foregroundStyle(Color.traceTertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .frame(height: HubHomeMetrics.titleLine)
    }

    /// The last message with who sent it; then the marks.
    private var lastLine: some View {
        HStack(spacing: 8) {
            Group {
                preview
            }
            .cmuxFont(size: 12)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            marks
        }
        .frame(minHeight: isPinned ? HubHomeMetrics.markLine : HubHomeMetrics.previewLine)
    }

    /// Whether something in it is new to the person.
    private var isUnseen: Bool {
        summary.unread > 0 || summary.hasActivity
    }

    /// "Bravo: tests pass", the sender in its own color; "You:" for the person.
    private var preview: Text {
        guard let last = summary.last else {
            return Text(String(localized: "trace.hub.noMessages", defaultValue: "No messages yet", bundle: .module))
                .foregroundStyle(Color.traceTertiary)
        }
        let line = HubConversationSummary.previewLine(of: last)
        let sender: Text
        switch last.author {
        case .owner:
            sender = Text(String(localized: "trace.hub.you", defaultValue: "You", bundle: .module) + ": ").foregroundStyle(Color.traceAccentText)
        case let .member(panelID):
            let member = summary.members.first { $0.member.panelID == panelID }
            sender = Text(HubConversationSummary.previewName(member?.member.name ?? "") + ": ").foregroundStyle(member.map { Color.traceMember($0.index) } ?? Color.traceSecondary)
        }
        return sender + Text(line).foregroundStyle(Color.traceSecondary)
    }

    /// Shows the owner's unread count, or a quiet dot for new conversation among agents.
    @ViewBuilder
    private var marks: some View {
        if summary.unread > 0 {
            UnreadBadge(count: summary.unread, size: .hub)
        } else if summary.hasActivity {
            Circle()
                .fill(Color.traceHubActivity)
                .frame(width: 8, height: 8)
                .accessibilityLabel(String(localized: "trace.hub.newActivity", defaultValue: "New activity", bundle: .module))
        }
    }
}

/// A small grey label after a name: a member's role ("CEO", "Technical lead"), or that a team
/// ended.
struct HubRoleTag: View {
    let word: String

    var body: some View {
        Text(word)
            .cmuxFont(size: 10, weight: .semibold)
            .foregroundStyle(Color.traceSecondary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.traceHover))
    }
}

/// The small label on the member that reports to the person. Left out for a member whose name
/// already says it: a CEO called "CEO" is not labelled twice.
struct HubCEOTag: View {
    /// The member's name; empty where the label is wanted whatever the name.
    var name = ""

    var body: some View {
        if !Self.isSaid(by: name) {
            HubRoleTag(word: Self.word)
        }
    }

    nonisolated private static var word: String {
        String(localized: "trace.hub.ceo", defaultValue: "CEO", bundle: .module)
    }

    /// Whether a member's name is the label's own word, whatever its case.
    nonisolated static func isSaid(by name: String) -> Bool {
        name.trimmingCharacters(in: .whitespacesAndNewlines).compare(word, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
}

/// The pin on the person's line with the CEO, which the chat list keeps first: outlined and
/// upright, as the approved design draws it.
struct HubPinMark: View {
    var body: some View {
        HubPinShape()
            .stroke(Color.traceTertiary, style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
            .frame(width: 11, height: 11)
            .accessibilityLabel(String(localized: "trace.hub.pinned", defaultValue: "Pinned", bundle: .module))
    }
}

/// Where the open chat goes beside the list while none is open.
struct HubNoChatPlaceholder: View {
    var body: some View {
        Text(String(localized: "trace.hub.chooseConversation", defaultValue: "Choose a conversation", bundle: .module))
            .cmuxFont(size: 13)
            .foregroundStyle(Color.traceTertiary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The full-screen switch of the hub: on, the list and the chat side by side cover the terminals;
/// off, the terminals and the hub's own width are back. Escape also turns it off.
struct HubFullScreenSwitch {
    let isOn: Bool
    let toggle: () -> Void
}

/// The header button of ``HubFullScreenSwitch``.
struct HubFullScreenButton: View {
    let fullScreen: HubFullScreenSwitch

    var body: some View {
        TraceIconButton(
            systemImage: fullScreen.isOn ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
            help: fullScreen.isOn
                ? String(localized: "trace.hub.exitFullScreen", defaultValue: "Leave full screen (Esc)", bundle: .module)
                : String(localized: "trace.hub.fullScreen", defaultValue: "Show the chats full screen", bundle: .module),
            size: TraceMetrics.controlHeight,
            isOn: fullScreen.isOn,
            action: fullScreen.toggle
        )
        .hubFirstClick()
    }
}
