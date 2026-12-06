// Adapted from ChatBubbles (https://github.com/halilozel1903/ChatBubbles, commit ae35828,
// Sources/ChatBubbles/Views/ChatView.swift, `MessageRow`): the name above the first bubble of
// a group, the avatar beside the last, the footer under the bubble; trimmed of reactions.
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

/// One post as the thread draws it. An agent's sits on the left: in a group conversation its
/// sender's name, in its color with its role, above the first bubble of a group, and its disc
/// beside the last. The person's own sits on the right, in the app's blue. A hire's brief says
/// so above its bubble; the delivery line goes under the bubble.
///
/// Equatable, and used with `.equatable()` below the thread's lazy stack: it takes values and
/// closures only (the snapshot rule of the cmux-debugging skill), and a row whose post, place
/// and team did not change skips its body when another message arrives.
struct HubMessageRow: View, Equatable {
    let message: HubTranscriptMessage
    /// Who wrote it, with its color; nil for the person, and for a terminal the team never held.
    let author: HubMember?
    /// Whether its group is headed by the author's name: where several agents talk, and for an
    /// author from outside the conversation. In the person's own line with one agent, the
    /// header already says who answers.
    let namesAuthor: Bool
    /// The team, for what a delivery line says: only its state and its members count.
    let link: SessionLink
    /// Opens the post's Message info; nil on that page itself, which offers no way to it.
    var info: ((SessionLinkPost) -> Void)?

    /// Counts the rows built, in tests; nil in the app.
    @Environment(\.hubTranscriptProbe) private var probe

    /// Everything the row draws from: the closure always does the same thing.
    nonisolated static func == (lhs: HubMessageRow, rhs: HubMessageRow) -> Bool {
        lhs.message == rhs.message && lhs.author == rhs.author && lhs.namesAuthor == rhs.namesAuthor
            && lhs.link.state == rhs.link.state && lhs.link.members == rhs.link.members
    }

    var body: some View {
        let _ = probe?.noteRow()
        let post = message.post
        let position = message.position
        let isOwner = post.author == .owner
        HStack(alignment: .bottom, spacing: HubThreadMetrics.avatarGap) {
            if !isOwner {
                // The disc beside the last bubble of a group; the same room beside the others.
                if position.isGroupEnd, let author {
                    HubAvatar(member: author, size: HubThreadMetrics.avatarSize)
                } else {
                    Color.clear.frame(width: HubThreadMetrics.avatarSize, height: 1)
                }
            }
            VStack(alignment: isOwner ? .trailing : .leading, spacing: 3) {
                if !isOwner, namesAuthor, position.isGroupStart, let author {
                    HubAuthorLine(author: author)
                        .padding(.horizontal, HubBubble.horizontalPadding + HubBubbleShape.tailInset)
                }
                if post.isBrief {
                    Label(String(localized: "trace.hub.hireBrief", defaultValue: "Hire brief", bundle: .module), systemImage: "doc.text")
                        .cmuxFont(size: 11, weight: .medium)
                        .foregroundStyle(Color.traceTertiary)
                        .padding(.horizontal, HubBubble.horizontalPadding + HubBubbleShape.tailInset)
                }
                HubBubble(post: post, isOwner: isOwner, position: position, info: info.map { open in { open(post) } })
                HubDeliveryLine(post: post, link: link, info: { info?(post) })
                    .padding(isOwner ? .trailing : .leading, HubBubbleShape.tailInset)
            }
            .frame(maxWidth: .infinity, alignment: isOwner ? .trailing : .leading)
        }
        .padding(.leading, isOwner ? HubThreadMetrics.ownerLeadingMargin : 0)
        // Groups stand apart; the bubbles of one group sit close.
        .padding(.top, position.isGroupStart ? 10 : 2)
    }
}

/// An author's name in its color, then its role in the team in grey: "Backend · Technical lead".
struct HubAuthorLine: View {
    let author: HubMember

    var body: some View {
        HStack(spacing: 4) {
            Text(author.member.name)
                .cmuxFont(size: 12, weight: .semibold)
                .foregroundStyle(Color.traceMember(author.index))
                .lineLimit(1)
            if let role = author.roleWord {
                Text(verbatim: "· " + role)
                    .cmuxFont(size: 11)
                    .foregroundStyle(Color.traceTertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .frame(height: HubThreadMetrics.nameLine)
    }
}

extension HubMember {
    /// Its role as the team names it, the word every agent is told ("CEO", "CTO", "Technical
    /// lead", "Worker"), said beside its name; nil when its name already says it.
    var roleWord: String? {
        let word = HubDetailsTag(rank: member.rank).text
        let name = member.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.compare(word, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame ? nil : word
    }
}
