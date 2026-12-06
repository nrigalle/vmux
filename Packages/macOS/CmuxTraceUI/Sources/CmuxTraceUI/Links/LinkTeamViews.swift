import CmuxFoundation
import CmuxTrace
import SwiftUI

/// The line under the hub's title: how many members the team has and how many work. A caption,
/// never a call for attention: the area under the header says what needs the person.
struct LinkSummaryLine: View {
    let summary: LinkSummary

    var body: some View {
        Text(summary.text)
            .cmuxFont(size: 11)
            .foregroundStyle(Color.traceTertiary)
            .lineLimit(1)
    }
}

/// One area, under the header, for the one thing that needs the person: messages they paused, a
/// member waiting on an answer, a member whose prompt holds their draft, a warning nobody under
/// them could take, or a hire that did not start. Once nothing needs them, what they should
/// see without deciding it.
struct LinkAttentionArea: View {
    let link: SessionLink
    let waits: [UUID: SessionLinkWait]
    /// Why the teams could not be saved, nil when they are: while set, nothing is typed.
    let storageError: String?
    let focusTerminal: (UUID) -> Void
    let update: (@escaping (inout SessionLink) -> Void) -> Void
    /// Whether the row shows its full explanation at first, for a row drawn that way.
    var showsDetail = false

    /// What the area says and the one thing its button does; a second, quieter button when
    /// there is another way out.
    struct Issue {
        let symbol: String
        let title: String
        let detail: String
        /// Nil when the person can do nothing about it from here.
        var action: String?
        var perform: () -> Void = {}
        var otherAction: String?
        var performOther: (() -> Void)?
        /// Amber for what needs the person; grey for what they only see.
        var tint: Color = .traceAttention
        /// "Dismiss" on a warning: the person takes it off for good. Nil for anything else.
        var dismissTitle: String?
        var dismiss: (@MainActor () -> Void)?
    }

    var body: some View {
        if let issue {
            // One compact row above his messages (turn 42); its full explanation opens below.
            VStack(spacing: 0) {
                HubAttentionRow(issue: issue, isOpen: showsDetail)
                LinkDivider()
            }
        }
    }

    /// The first hire that did not start, said once nothing else needs the person: who it was,
    /// why it did not start, who asked for it, and the way to take it off the team's page.
    private var failedHire: Issue? {
        for hire in HubPendingHire.all(in: link) {
            guard case let .failed(reason) = hire.state else { continue }
            var detail = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            if detail.isEmpty {
                detail = String(localized: "trace.hub.hire.failedExplanation", defaultValue: "Its session could not be started.", bundle: .module)
            }
            if let hirer = link.member(inPanel: hire.hirer)?.name {
                detail += " " + String.localizedStringWithFormat(String(localized: "trace.hub.hire.askedBy", defaultValue: "%@ asked for this hire.", bundle: .module), hirer)
            }
            let requestID = hire.id
            return Issue(
                symbol: "person.crop.circle.badge.exclamationmark",
                title: String.localizedStringWithFormat(String(localized: "trace.hub.hire.failedTitle", defaultValue: "%@ did not start", bundle: .module), hire.name),
                detail: detail,
                action: String(localized: "trace.hub.hire.clear", defaultValue: "Clear", bundle: .module),
                perform: { update { HubPendingHire.clearFailed(requestID, in: &$0) } }
            )
        }
        return nil
    }

    /// What stops everything first (the links cannot be saved, the person paused messages);
    /// else the first member waiting on the person, with how many more do; else a warning that
    /// reached them; else a hire that did not start; else the hires that wait for the leads.
    var issue: Issue? {
        if let storageError, link.state != .ended {
            return Issue(
                symbol: "externaldrive.badge.exclamationmark",
                title: String(localized: "trace.link.notSavedTitle", defaultValue: "The team could not be saved", bundle: .module),
                detail: String(localized: "trace.link.notSavedExplanation", defaultValue: "No message is typed until saving works again.", bundle: .module) + " " + storageError
            )
        }
        if case .paused = link.state {
            return Issue(
                symbol: "pause.circle.fill",
                title: String(localized: "trace.link.pausedTitle", defaultValue: "Messages are paused", bundle: .module),
                detail: String(localized: "trace.link.pausedExplanation", defaultValue: "Nothing is delivered until you resume.", bundle: .module),
                action: String(localized: "trace.link.resume", defaultValue: "Resume messages", bundle: .module),
                perform: { update { $0.resume() } }
            )
        }
        guard link.state != .ended else { return nil }
        // No member's wait is called out here any more (agreed plan, item 49; turn 78): the
        // rows say each member's state.
        return failedHire
    }
}

/// What needs the person, as one compact row: its glyph, its title on one line, a disclosure
/// for the full explanation, and its acts as quiet links. Open, the title shows whole and the
/// explanation under it.
struct HubAttentionRow: View {
    /// The row's height while closed, in points.
    static let height: CGFloat = 32

    let issue: LinkAttentionArea.Issue
    @State private var isOpen: Bool

    init(issue: LinkAttentionArea.Issue, isOpen: Bool = false) {
        self.issue = issue
        _isOpen = State(initialValue: isOpen)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: issue.symbol)
                    .cmuxFont(size: 12, weight: .semibold)
                    .foregroundStyle(issue.tint)
                    .frame(width: 16)
                Text(issue.title)
                    .cmuxFont(size: 12, weight: .medium)
                    .foregroundStyle(Color.traceText)
                    .lineLimit(isOpen ? nil : 1)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: isOpen)
                if !issue.detail.isEmpty {
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { isOpen.toggle() }
                    } label: {
                        Image(systemName: "chevron.down")
                            .cmuxFont(size: 9, weight: .semibold)
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                            .foregroundStyle(Color.traceSecondary)
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(isOpen
                        ? String(localized: "trace.link.attentionLess", defaultValue: "Hide the explanation", bundle: .module)
                        : String(localized: "trace.link.attentionMore", defaultValue: "Show the explanation", bundle: .module))
                    .accessibilityLabel(isOpen
                        ? String(localized: "trace.link.attentionLess", defaultValue: "Hide the explanation", bundle: .module)
                        : String(localized: "trace.link.attentionMore", defaultValue: "Show the explanation", bundle: .module))
                }
                Spacer(minLength: 8)
                if let action = issue.action {
                    link(action, color: .traceAccentText, perform: issue.perform)
                }
                if let other = issue.otherAction, let performOther = issue.performOther {
                    link(other, color: .traceAccentText, perform: performOther)
                }
                if let title = issue.dismissTitle, let dismiss = issue.dismiss {
                    link(title, color: .traceSecondary, perform: dismiss)
                }
            }
            .frame(minHeight: Self.height, maxHeight: isOpen ? nil : Self.height)
            if isOpen {
                Text(issue.detail)
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 24)
                    .padding(.bottom, 9)
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.traceControl.opacity(0.35))
    }

    /// One act as a quiet link.
    private func link(_ title: String, color: Color, perform: @escaping () -> Void) -> some View {
        Button(title, action: perform)
            .buttonStyle(.plain)
            .cmuxFont(size: 12, weight: .medium)
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
    }
}
