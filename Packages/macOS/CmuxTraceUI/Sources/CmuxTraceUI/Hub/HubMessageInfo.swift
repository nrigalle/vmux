import CmuxFoundation
import CmuxTrace
import SwiftUI

/// A post in full, in place of its conversation: the message as it reads in the thread, then
/// every member it went to with that member's own delivery.
struct HubMessageInfo: View {
    private let link: SessionLink
    private let post: SessionLinkPost
    private let members: [HubMember]
    private let back: () -> Void

    @State private var copyFeedback: CopyFeedback?

    /// - Parameters:
    ///   - link: The link the post belongs to.
    ///   - post: The post.
    ///   - members: The conversation's agents, in the link's order.
    ///   - back: Returns to the conversation.
    init(link: SessionLink, post: SessionLinkPost, members: [HubMember], back: @escaping () -> Void) {
        self.link = link
        self.post = post
        self.members = members
        self.back = back
    }

    var body: some View {
        VStack(spacing: 0) {
            HubPageHeader(title: String(localized: "trace.hub.messageInfo", defaultValue: "Message info", bundle: .module), back: back) {
                TraceIconButton(
                    systemImage: copyFeedback == .copied ? "checkmark" : "doc.on.doc",
                    help: String(localized: "trace.link.copyMessage", defaultValue: "Copy message", bundle: .module),
                    size: TraceMetrics.controlHeight,
                    tint: copyFeedback == .copied ? .traceSuccess : nil
                ) {
                    copyFeedback = HubMessageClipboard().copy(post.text) ? .copied : .nothingToCopy
                }
            }
            LinkDivider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HubDayChip(date: post.createdAt)
                    message
                    recipients
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 14)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .task(id: copyFeedback) {
            guard copyFeedback != nil else { return }
            try? await Task.sleep(for: CopyFeedback.displayDuration)
            copyFeedback = nil
        }
    }

    // MARK: The message

    /// The message where it sits in the thread: the person's on the right, an agent's on the
    /// left under its disc, name and role, as the thread draws it.
    private var message: some View {
        var author: HubMember?
        if case let .member(panelID) = post.author {
            author = members.first { $0.member.panelID == panelID } ?? HubMember.of(panelID, in: link)
        }
        return HubMessageRow(message: HubTranscriptMessage(post: post, position: .single), author: author, namesAuthor: true, link: link)
    }

    // MARK: Who it went to

    private var recipients: some View {
        let recipients = HubRecipient.all(of: post, in: link)
        return VStack(alignment: .leading, spacing: 0) {
            Text(String(localized: "trace.hub.sentTo", defaultValue: "Sent to", bundle: .module))
                .cmuxFont(size: 11, weight: .semibold)
                .foregroundStyle(Color.traceTertiary)
                .padding(.horizontal, 4)
                .padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            if recipients.isEmpty {
                Text(String(localized: "trace.hub.onlyForYou", defaultValue: "Only you. It was not typed into any terminal.", bundle: .module))
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .padding(.top, 4)
            } else {
                ForEach(recipients) { recipient in
                    HubRecipientRow(recipient: recipient, link: link)
                    if recipient.id != recipients.last?.id {
                        LinkDivider()
                            .padding(.leading, HubRecipientRow.textInset)
                    }
                }
            }
        }
    }
}

/// One member a post went to: its disc and name, when it got the message, and how far that
/// delivery went, in a sentence that may take the lines it needs.
struct HubRecipientRow: View {
    let recipient: HubRecipient
    let link: SessionLink

    /// Where a row's text starts from its leading side, in points: past its disc.
    static let textInset: CGFloat = 4 + HubThreadMetrics.avatarSize + 10

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            avatar
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(recipient.member?.member.name ?? String(localized: "trace.hub.formerMember", defaultValue: "Former member", bundle: .module))
                            .cmuxFont(size: 13, weight: .semibold)
                            .foregroundStyle(recipient.member == nil ? Color.traceSecondary : Color.traceText)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        if let settledAt {
                            Text(settledAt.formatted(.dateTime.hour().minute()))
                                .cmuxFont(size: 11)
                                .foregroundStyle(Color.traceTertiary)
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    LinkDeliveryLine(message: recipient.message, link: link, lineLimit: nil)
                }
                .accessibilityElement(children: .combine)

            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The member's disc; a plain one for a member that left the team.
    @ViewBuilder
    private var avatar: some View {
        if let member = recipient.member {
            HubAvatar(member: member, size: HubThreadMetrics.avatarSize)
        } else {
            Image(systemName: "person.fill")
                .cmuxFont(size: 11)
                .foregroundStyle(Color.traceSecondary)
                .frame(width: HubThreadMetrics.avatarSize, height: HubThreadMetrics.avatarSize)
                .background(Circle().fill(Color.traceControl))
        }
    }

    /// When Enter was pressed on it, or when it arrived; nil while neither happened.
    private var settledAt: Date? {
        switch recipient.message.state {
        case let .sent(at): at
        case .queued, .attempted, .cancelled: nil
        }
    }
}
