import CmuxFoundation
import CmuxTrace
import SwiftUI

/// What a member's row asks the page to do.
struct HubDetailsRowActions {
    /// Brings the member's terminal forward.
    let openTerminal: () -> Void
    /// Makes the member the CEO, or with false leaves the team without one.
    /// Makes the member the CTO, or with false leaves the team without one.
    /// Holds the member's messages, or with false lets them through again.
    /// Makes a session the person linked a lead, or with false takes that level back.
    /// Removes the member from the team and says why it could not, nil when it did. Nil when
    /// the app gave the page no way to remove a member: the row then does not offer it.
    /// Lets the member go or brings it back, at once (L15); answers why it did not happen. Nil:
    /// the row offers neither.
    var staff: ((HubStaffLabel.Act) -> String?)?
}

/// One member in the table. It follows the pointer and hands the rest to
/// ``HubDetailsRowContent``: at rest the row is the mock-up's, and the "…" menu shows only
/// while the pointer is over it.
struct HubDetailsRowView: View {
    let row: HubDetailsRow
    let columns: HubDetailsColumns
    let link: SessionLink
    let waits: [UUID: SessionLinkWait]
    /// Whether a hairline closes the row: every row but the last.
    let showsSeparator: Bool
    let actions: HubDetailsRowActions
    /// Asks the person to confirm the member's removal; nil when the row cannot offer it.

    @State private var isHovered = false

    var body: some View {
        HubDetailsRowContent(
            row: row, columns: columns, link: link, waits: waits, showsSeparator: showsSeparator, showsMore: isHovered, actions: actions
        )
        .onHover { isHovered = $0 }
    }
}

/// A member's row drawn from plain values: its place in the hierarchy, its role, its model,
/// whom it reports to, what it is doing, and its action. 56 points high, then its hairline.
struct HubDetailsRowContent: View {
    let row: HubDetailsRow
    let columns: HubDetailsColumns
    let link: SessionLink
    let waits: [UUID: SessionLinkWait]
    let showsSeparator: Bool
    /// Whether the "…" menu beside the action is visible.
    let showsMore: Bool
    let actions: HubDetailsRowActions
    /// Asks the person to confirm the member's removal; nil when the row cannot offer it.

    private var member: SessionLinkMember { row.member.member }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: HubDetailsMetrics.columnSpacing) {
                memberCell
                if let width = columns.role {
                    roleCell.frame(width: width, alignment: .leading)
                }
                if let width = columns.model {
                    HubDetailsModelCell(name: row.modelName, effort: row.effort, modelID: row.modelID)
                        .frame(width: width, alignment: .leading)
                }
                if let width = columns.reportsTo {
                    Text(row.reportsTo)
                        .cmuxFont(size: 13)
                        .foregroundStyle(Color.traceSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(row.reportsTo)
                        .frame(width: width, alignment: .leading)
                }
                stateCell
                actionCell
            }
            .padding(.horizontal, HubDetailsMetrics.rowInset)
            .hubDetailsHeight(HubDetailsMetrics.rowHeight)
            .contentShape(Rectangle())
            .contextMenu { menuItems }
            // One sentence for VoiceOver, and the row's choices as its actions.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.accessibilitySentence)
            .accessibilityActions {
                Button(Self.openTerminalTitle, action: actions.openTerminal)
            }
            if showsSeparator {
                LinkDivider()
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// Where what the row says under itself starts: at the role's column, or under the name
    /// where the role is written there.
    private var underRowInset: CGFloat {
        HubDetailsMetrics.rowInset + (columns.isStacked
            ? HubDetailsMetrics.indent(atDepth: row.depth) + HubDetailsMetrics.avatarSize + HubDetailsMetrics.memberSpacing
            : columns.member + HubDetailsMetrics.columnSpacing)
    }

    // MARK: Member

    /// The connector for a member under another, its disc, its name and its label. On a narrow
    /// table the role is written under the name.
    private var memberCell: some View {
        HStack(spacing: HubDetailsMetrics.memberSpacing) {
            HubDetailsConnector(depth: row.depth)
            HubDetailsAvatar(member: row.member)
            if columns.isStacked {
                VStack(alignment: .leading, spacing: 1) {
                    nameLine
                    if let introduction = row.pendingIntroduction {
                        // Under a name there is no room for the word "Introduction": how far
                        // it went is said alone, the word in its tooltip.
                        LinkDeliveryLine(message: introduction, link: link)
                            .help(Self.introductionTitle)
                    } else if !row.roleText.isEmpty {
                        Text(row.roleText)
                            .cmuxFont(size: 12)
                            .foregroundStyle(Color.traceSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(row.roleText)
                    }
                }
            } else {
                nameLine
            }
        }
        .frame(width: columns.member, alignment: .leading)
    }

    /// The name in bold, cut with an ellipsis before its label ever is.
    private var nameLine: some View {
        HStack(spacing: HubDetailsMetrics.memberSpacing) {
            Text(member.name)
                .cmuxFont(size: 13, weight: .bold)
                .foregroundStyle(Color.traceText)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(member.name)
            if let tag = row.tag {
                HubDetailsTagView(tag: tag)
                    .layoutPriority(1)
            }
        }
    }

    // MARK: Role

    /// The role on two lines at most, whole in its tooltip. A member that has not received its
    /// introduction says so under it, and the role keeps one line.
    private var roleCell: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !row.roleText.isEmpty {
                Text(row.roleText)
                    .cmuxFont(size: 13)
                    .foregroundStyle(Color.traceSecondary)
                    .lineSpacing(HubDetailsMetrics.textLineSpacing)
                    .lineLimit(row.pendingIntroduction == nil ? 2 : 1)
                    .truncationMode(.tail)
                    .help(row.roleText)
            }
            if let introduction = row.pendingIntroduction {
                introductionLine(introduction)
            }

        }
    }

    /// "Introduction", then how far its delivery went, in the words the hub uses everywhere.
    private func introductionLine(_ introduction: SessionLinkMessage) -> some View {
        HStack(spacing: 6) {
            Text(Self.introductionTitle)
                .cmuxFont(size: 12)
                .foregroundStyle(Color.traceTertiary)
                .lineLimit(1)
                .fixedSize()
            LinkDeliveryLine(message: introduction, link: link)
        }
    }

    // MARK: State

    /// What the member is doing: the state's word, and under it what makes it so (why it
    /// waits, what blocks it, when it was last seen). A state that counts time (idle, a task
    /// not started) is drawn again as the time passes.
    @ViewBuilder
    private var stateCell: some View {
        if row.countsTime {
            TimelineView(.periodic(from: .now, by: HubDetailsMetrics.stateRefreshInterval)) { context in
                HubDetailsStateCell(state: row.state(now: context.date), width: columns.state)
            }
        } else {
            HubDetailsStateCell(state: row.state(), width: columns.state)
        }
    }

    // MARK: Action

    /// "Open terminal" at the row's trailing edge, as in the mock-up. The "…" menu sits before
    /// it, over the room between the columns, so nothing moves when it appears.
    private var actionCell: some View {
        VStack(alignment: .trailing, spacing: 0) {
            HStack(spacing: HubDetailsMetrics.moreSpacing) {
                HubDetailsMoreMenu(isRevealed: showsMore) { menuItems }
                Button(action: actions.openTerminal) {
                    Text(Self.openTerminalTitle)
                        .cmuxFont(size: 12)
                        .lineLimit(1)
                        .hubDetailsCaptionLine()
                        // Two roster clicks stack under it: it gives them room in the row.
                        .hubDetailsHeight(row.staff.acts.count > 1 && actions.staff != nil ? 18 : 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(HubDetailsLinkButtonStyle())
            }
            // At its own size, wider than its column: the menu overflows on the leading side.
            .fixedSize()
            // Let go or Bring back, one click (L15), within the column: two clicks that do
            // not fit side by side go one under the other.
            if let staff = actions.staff {
                HubStaffButton(label: row.staff, perform: staff)
                    .frame(width: columns.action, alignment: .trailing)
            }
        }
        .frame(width: columns.action, alignment: .trailing)
    }

    // MARK: Words

    private static var introductionTitle: String {
        String(localized: "trace.hub.introduction", defaultValue: "Introduction", bundle: .module)
    }

    private static var openTerminalTitle: String {
        String(localized: "trace.link.openTerminal", defaultValue: "Open terminal", bundle: .module)
    }

    /// What the "…" menu and the row's context menu offer.
    @ViewBuilder
    private var menuItems: some View {
        Button(Self.openTerminalTitle, action: actions.openTerminal)
    }

}

/// A member's state in its column: the mock-up's dot and word for a member at work or idle,
/// any other state with the glyph, the word and the color the hub gives it everywhere, then one
/// quieter line for what makes it so. The word holds on one line: its column is as wide as the
/// longest state on the page whenever the role can give the room.
struct HubDetailsStateCell: View {
    let state: HubMemberState
    let width: CGFloat

    var body: some View {
        let tint = state.isWorking || state.isStopped ? Color.traceText : state.tint
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: HubDetailsMetrics.stateMarkSpacing) {
                Group {
                    if state.isWorking {
                        Circle().fill(Color.traceRunning)
                    } else if state.isStopped {
                        Circle().strokeBorder(Color.traceMuted, lineWidth: 1.5)
                    } else {
                        // Wider than the dot it replaces and centered on it, so the words of
                        // every row start on one line.
                        Image(systemName: state.symbol)
                            .cmuxFont(size: 10, weight: .semibold)
                            .foregroundStyle(state.tint)
                            .fixedSize()
                    }
                }
                .frame(width: HubDetailsMetrics.stateMarkSize, height: HubDetailsMetrics.stateMarkSize)
                // The last resort, on a page too narrow for the word's one line: two lines, set
                // smaller, the same for every state it happens to.
                ViewThatFits(in: .horizontal) {
                    Text(state.word)
                        .cmuxFont(size: 13)
                        .lineLimit(1)
                    Text(state.word)
                        .cmuxFont(size: HubDetailsMetrics.narrowStateTextSize)
                        .lineLimit(2)
                }
                .foregroundStyle(tint)
            }
            if let detail = state.detail {
                // Its column holds it on one line where the role can give the room; a longer one
                // (a blocker) takes a second line before it is cut.
                Text(detail)
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceTertiary)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, HubDetailsMetrics.stateMarkSize + HubDetailsMetrics.stateMarkSpacing)
            }
        }
        .help(state.detail.map { state.word + "\n" + $0 } ?? state.word)
        .frame(width: width, alignment: .leading)
    }
}

