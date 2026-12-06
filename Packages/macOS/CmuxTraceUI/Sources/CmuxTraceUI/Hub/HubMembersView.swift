import CmuxFoundation
import CmuxTrace
import SwiftUI

/// The members of a conversation, in its place: each with its disc, what it does and what it is
/// doing now, and what the person does with a member from here: write to it, open its
/// terminal, hold its messages. Who reports to whom, and the choice of the CEO, are on the
/// Details page. The agents of it that left the team since are named apart, under the
/// members: nothing can be asked of them any more.
struct HubMembersView: View {
    let link: SessionLink
    /// The conversation's agents, in the team's order, also the ones that left.
    let members: [HubMember]
    /// Each member's state, as the app reads it from its screen.
    let waits: [UUID: SessionLinkWait]
    /// Returns to the conversation.
    let back: () -> Void
    let focusTerminal: (UUID) -> Void
    /// Holds a member's messages, or lets them through again.
    /// Opens the person's own line with a member, ready to type.
    var message: (UUID) -> Void = { _ in }
    /// Lets a member go or brings it back, at once (L15); answers why it did not happen. Nil:
    /// no row offers it.
    var staff: ((HubStaffLabel.Act, UUID) -> String?)?

    /// What the app tells the hub live about each member.
    @Environment(\.hubLive) private var live

    /// One member's row, with what the person does with it from here.
    private func row(of member: HubMember, tree: HubTeamTree) -> HubMemberRow {
        let panelID = member.member.panelID
        let level = tree.level(of: member.id)
        var row = HubMemberRow(
            member: member,
            isCEO: link.ceo == panelID,
            isCTO: link.cto == panelID && link.ceo != panelID,
            level: level,
            state: live.state(of: member, waits: waits, in: link),
            waiting: link.log.filter { $0.to == panelID && $0.isPending }.count,
            isEnded: link.state == .ended,
            focusTerminal: { focusTerminal(panelID) },
            message: { message(panelID) }
        )
        row.staffLabel = live.staffLabel(of: panelID, in: link, waits: waits)
        if let staff {
            row.staff = { staff($0, panelID) }
        }
        return row
    }

    var body: some View {
        // In the order the Details page reads: the leads, each with its people.
        let tree = HubTeamTree(link: link)
        let current = tree.ordered(members.filter(\.isCurrent))
        let gone = members.filter { !$0.isCurrent }
        VStack(spacing: 0) {
            HubPageHeader(title: String(localized: "trace.link.membersTitle", defaultValue: "Members", bundle: .module), back: back)
            LinkDivider()
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(current) { member in
                        row(of: member, tree: tree)
                        if member.id != current.last?.id {
                            LinkDivider()
                                .padding(.leading, HubMemberRow.textInset)
                                .padding(.trailing, HubMemberRow.sideInset)
                        }
                    }
                    if !gone.isEmpty {
                        Text(String(localized: "trace.hub.leftHeading", defaultValue: "Left the team", bundle: .module))
                            .cmuxFont(size: 11, weight: .semibold)
                            .foregroundStyle(Color.traceTertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, HubMemberRow.sideInset)
                            .padding(.top, current.isEmpty ? 10 : 16)
                            .padding(.bottom, 2)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(gone) { member in
                            HubLeftMemberRow(member: member)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// An agent of the conversation that left the team: its name and what it did, and when it
/// left. Nothing to press: it takes no message, and its terminal is the team's no more.
struct HubLeftMemberRow: View {
    let member: HubMember

    var body: some View {
        HStack(alignment: .top, spacing: HubMemberRow.avatarGap) {
            HubAvatar(member: member, size: HubMemberRow.avatarSize, saysWhoIsThere: true)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(member.member.name)
                    .cmuxFont(size: 13, weight: .bold)
                    .foregroundStyle(Color.traceSecondary)
                    .lineLimit(1)
                if !member.member.role.isEmpty {
                    Text(member.member.role)
                        .cmuxFont(size: 12)
                        .foregroundStyle(Color.traceTertiary)
                        .lineLimit(1)
                        .help(member.member.role)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let leftAt = member.leftAt {
                Text(Self.left(leftAt))
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceTertiary)
                    .lineLimit(1)
                    .fixedSize()
                    .help(leftAt.formatted(date: .abbreviated, time: .shortened))
            }
        }
        .padding(.horizontal, HubMemberRow.sideInset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// "Left 15:02", "Left Oct 3".
    static func left(_ date: Date, now: Date = Date(), format: TraceFormat = TraceFormat()) -> String {
        String.localizedStringWithFormat(String(localized: "trace.hub.leftAt", defaultValue: "Left %@", bundle: .module), format.shortDate(date, now: now))
    }
}

/// One member of a conversation: its disc and name, its role, what it is doing and how many
/// messages wait for it, then Message, Open terminal and Hold messages (Allow messages once
/// held).
struct HubMemberRow: View {
    let member: HubMember
    /// Whether it is the member that reports to the person.
    let isCEO: Bool
    /// Whether it is the CTO, the lead that runs the technical leads.
    var isCTO = false
    /// The level it works at; its tag shows beside its name, "CEO" for the CEO, "CTO" for the CTO.
    var level: HubLevel?
    /// What it is doing, as the hub says it.
    let state: HubMemberState
    /// Messages that wait to be typed into its prompt.
    let waiting: Int
    /// Whether its team ended: nothing is written, held or delivered any more.
    let isEnded: Bool
    let focusTerminal: () -> Void
    /// Opens the person's own line with the member.
    var message: () -> Void = {}
    /// Where it stands on the roster (L15).
    var staffLabel = HubStaffLabel(word: HubStaffLabel.onTeamWord, acts: [], failure: nil)
    /// Lets it go or brings it back; nil offers neither.
    var staff: ((HubStaffLabel.Act) -> String?)?

    /// What it does: its role; for the CTO without one, what the seat does.
    private var roleText: String {
        guard member.member.role.isEmpty, isCTO else { return member.member.role }
        return String(localized: "trace.hub.details.ctoRole", defaultValue: "Runs the technical leads", bundle: .module)
    }

    /// Insets of a row, in points: from the page's sides, and from the leading side to its text.
    static let sideInset: CGFloat = 12
    static let avatarSize: CGFloat = 30
    static let avatarGap: CGFloat = 10
    static let textInset = sideInset + avatarSize + avatarGap
    /// The most the line under a state takes, so that the name and role keep their room.
    static let detailWidth: CGFloat = 150

    var body: some View {
        HStack(alignment: .top, spacing: Self.avatarGap) {
            HubAvatar(member: member, size: Self.avatarSize)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                // Who it is and what it does on the left; how it is doing on the right.
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(member.member.name)
                                .cmuxFont(size: 13, weight: .bold)
                                .foregroundStyle(Color.traceText)
                                .lineLimit(1)
                            if isCEO {
                                HubCEOTag(name: member.member.name)
                            } else if isCTO {
                                if let tag = HubDetailsTag.seat(.cto, name: member.member.name) {
                                    HubDetailsTagView(tag: tag)
                                }
                            } else if let level {
                                HubDetailsTagView(tag: HubDetailsTag(level: level))
                            }
                        }
                        Text(roleText.isEmpty ? String(localized: "trace.link.noRole", defaultValue: "No role specified.", bundle: .module) : roleText)
                            .cmuxFont(size: 12)
                            .foregroundStyle(roleText.isEmpty ? Color.traceTertiary : Color.traceSecondary)
                            .lineSpacing(2)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .help(member.member.role)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .trailing, spacing: 3) {
                        HubMemberStateLabel(state: state)
                        if let detail = state.detail {
                            // Why it waits, what blocks it, when it was last seen.
                            Text(detail)
                                .cmuxFont(size: 11)
                                .foregroundStyle(Color.traceTertiary)
                                .multilineTextAlignment(.trailing)
                                .lineLimit(2)
                                .frame(maxWidth: Self.detailWidth, alignment: .trailing)
                                .fixedSize(horizontal: false, vertical: true)
                                .help(detail)
                        }
                        if waiting > 0 {
                            Text(String.localizedStringWithFormat(String(localized: "trace.link.queuedCount", defaultValue: "%lld waiting", bundle: .module), Int64(waiting)))
                                .cmuxFont(size: 11)
                                .foregroundStyle(Color.traceTertiary)
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                }
                .accessibilityElement(children: .combine)
                HStack(spacing: 14) {
                    if !isEnded {
                        Button(String(localized: "trace.hub.message", defaultValue: "Message", bundle: .module), action: message)
                            .accessibilityLabel(String.localizedStringWithFormat(String(localized: "trace.hub.composerPlaceholder", defaultValue: "Message %@", bundle: .module), member.member.name))
                    }
                    Button(String(localized: "trace.link.openTerminal", defaultValue: "Open terminal", bundle: .module), action: focusTerminal)
                        .accessibilityLabel(String.localizedStringWithFormat(String(localized: "trace.hub.openTerminalOf", defaultValue: "Open %@’s terminal", bundle: .module), member.member.name))

                }
                .buttonStyle(HubTextButtonStyle())
                // Let go or Bring back, one click; its roster word while the app works on it.
                if let staff, !isEnded {
                    HubStaffButton(label: staffLabel, perform: staff)
                }
            }
        }
        .padding(.horizontal, Self.sideInset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What a member is doing, as the hub draws a state: a filled dot while it works, a hollow one
/// while it sits idle, else the state's own glyph; then the word. The color says the state,
/// never the member.
struct HubMemberStateLabel: View {
    /// What the hub says the member is doing.
    let state: HubMemberState
    /// Text size in points: 12 in a list, 11 as a caption.
    var size: CGFloat = 12
    /// The color of "Working" and "Idle", the two states that ask nothing of the person: the
    /// text's own in a list, a caption's under a title.
    var restTint: Color = .traceText

    /// Side of the working and idle dots, in points.
    private static let dotSize: CGFloat = 7

    var body: some View {
        HStack(spacing: size < 12 ? 5 : 6) {
            if state.isWorking {
                Circle()
                    .fill(Color.traceRunning)
                    .frame(width: Self.dotSize, height: Self.dotSize)
            } else if state.isStopped {
                Circle()
                    .strokeBorder(Color.traceMuted, lineWidth: 1.5)
                    .frame(width: Self.dotSize, height: Self.dotSize)
            } else {
                Image(systemName: state.symbol)
                    .cmuxFont(size: size - 2, weight: .semibold)
                    .foregroundStyle(state.tint)
            }
            Text(state.word)
                .cmuxFont(size: size)
                .foregroundStyle(state.isWorking || state.isStopped ? restTint : state.tint)
                .lineLimit(1)
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
    }
}
