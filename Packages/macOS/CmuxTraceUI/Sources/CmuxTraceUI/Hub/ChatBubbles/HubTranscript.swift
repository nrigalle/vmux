// Adapted from ChatBubbles (https://github.com/halilozel1903/ChatBubbles, commit ae35828,
// Sources/ChatBubbles/Logic/MessageGrouping.swift): its day separators and group positions,
// with the hub's own rows added (the person joining, what happened to the team).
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

import CmuxTrace
import Foundation

/// A conversation as it is read, oldest first: a separator before each day, each post with its
/// place in its group of consecutive posts by one author, the person's joining, and what
/// happened to the team. One flat row per post, so a page of the latest posts is a page of rows
/// however long a group runs.
struct HubTranscript: Equatable {
    enum Item: Identifiable, Equatable {
        /// The start of a day.
        case day(Date)
        /// The person's first post in a conversation where agents already talked.
        case joined(id: String)
        /// Something that happened to the team.
        case notice(HubNotice)
        case message(HubTranscriptMessage)

        var id: String {
            switch self {
            case let .day(date): "day-\(date.timeIntervalSince1970)"
            case let .joined(id): "joined-\(id)"
            case let .notice(notice): "notice-\(notice.id)"
            case let .message(message): Self.anchor(ofPost: message.post.id)
            }
        }

        /// The name a post's row goes by in the thread, for coming back to it.
        static func anchor(ofPost id: String) -> String {
            "post-\(id)"
        }
    }

    /// What a conversation held before the posts a transcript is made of, when it is only its
    /// latest part.
    enum Earlier: Equatable {
        /// Nothing: the transcript starts where the conversation does.
        case nothing
        /// Posts, none of them the person's.
        case agentsOnly
        /// Posts, the person's among them: they joined before what the transcript shows.
        case withThePerson
    }

    let items: [Item]
    /// Whether older posts were left out.
    var hasEarlier = false

    /// The longest pause between two posts of one group, in seconds.
    static let groupGap: TimeInterval = 600
    /// Posts a conversation shows at first, and how many more each time the top of its thread
    /// comes into sight: what opening costs, whatever the length of the conversation.
    static let pageSize = 30

    /// What the rows are made from before their places in groups are known.
    private enum Draft {
        case day(Date)
        case joined(id: String)
        case notice(HubNotice)
        case post(SessionLinkPost, continuesPrevious: Bool)
    }

    /// - Parameters:
    ///   - posts: The conversation's posts, oldest first.
    ///   - agentCount: How many agents the conversation holds: the "you joined" row only makes
    ///     sense between several.
    ///   - calendar: The calendar that says where a day starts.
    ///   - earlier: What the conversation held before `posts`.
    ///   - notices: What happened to the team, oldest first. Each sits at its time among the
    ///     posts, under its day, and ends the group before it.
    init(posts: [SessionLinkPost], agentCount: Int, calendar: Calendar = .current, after earlier: Earlier = .nothing, notices: [HubNotice] = []) {
        var drafts: [Draft] = []
        drafts.reserveCapacity(posts.count + notices.count + 8)
        var day: Date?
        var ownerSpoke = earlier == .withThePerson
        // Whether anybody wrote before the post at hand.
        var isPreceded = earlier != .nothing
        // The last post of the group being read; nil after anything that ends a group.
        var previous: SessionLinkPost?
        var waiting = notices[...]
        /// Starts a day when `date` is on another one than what came before.
        func enterDay(of date: Date) {
            let itsDay = calendar.startOfDay(for: date)
            guard itsDay != day else { return }
            drafts.append(.day(itsDay))
            day = itsDay
            previous = nil
        }
        /// Places the notices that happened up to `date`; all that are left for nil.
        func placeNotices(upTo date: Date?) {
            while let notice = waiting.first, date.map({ notice.at <= $0 }) ?? true {
                enterDay(of: notice.at)
                drafts.append(.notice(notice))
                previous = nil
                waiting = waiting.dropFirst()
            }
        }
        for post in posts {
            // What happened at the very moment of a post comes before it: a hire, then what
            // is said to it.
            placeNotices(upTo: post.createdAt)
            enterDay(of: post.createdAt)
            if post.author == .owner, !ownerSpoke {
                ownerSpoke = true
                // Said once, and only where agents were already talking among themselves.
                if agentCount > 1, isPreceded {
                    drafts.append(.joined(id: post.id))
                    previous = nil
                }
            }
            let continues = previous.map { earlier in
                let gap = post.createdAt.timeIntervalSince(earlier.createdAt)
                return earlier.author == post.author && gap >= 0 && gap <= Self.groupGap
            } ?? false
            drafts.append(.post(post, continuesPrevious: continues))
            previous = post
            isPreceded = true
        }
        placeNotices(upTo: nil)

        var items: [Item] = []
        items.reserveCapacity(drafts.count)
        for (index, draft) in drafts.enumerated() {
            switch draft {
            case let .day(date): items.append(.day(date))
            case let .joined(id): items.append(.joined(id: id))
            case let .notice(notice): items.append(.notice(notice))
            case let .post(post, continuesPrevious):
                var continuesNext = false
                if index + 1 < drafts.count, case let .post(_, next) = drafts[index + 1] { continuesNext = next }
                let position = HubBubblePosition(continuesPrevious: continuesPrevious, continuesNext: continuesNext)
                items.append(.message(HubTranscriptMessage(post: post, position: position)))
            }
        }
        self.items = items
    }

    /// The latest `count` posts of a conversation as a transcript. Posts are counted, not
    /// groups: a member that writes a thousand times in a row makes one group, and a page of it
    /// is still `count` posts. Only the posts shown are walked.
    /// - Parameters:
    ///   - posts: The conversation's posts, oldest first.
    ///   - count: How many of the latest to show; zero or less shows them all.
    ///   - notices: What happened to the team, oldest first. The ones older than the first post
    ///     shown come back with the earlier posts.
    static func tail(of posts: [SessionLinkPost], count: Int, agentCount: Int, calendar: Calendar = .current, notices: [HubNotice] = []) -> HubTranscript {
        let cut = count > 0 ? max(0, posts.count - count) : 0
        let shown = posts[cut...]
        guard cut > 0 else { return HubTranscript(posts: posts, agentCount: agentCount, calendar: calendar, notices: notices) }
        let earlier: Earlier = posts[..<cut].contains { $0.author == .owner } ? .withThePerson : .agentsOnly
        let shownNotices = shown.first.map { first in notices.filter { $0.at >= first.createdAt } } ?? notices
        var transcript = HubTranscript(posts: Array(shown), agentCount: agentCount, calendar: calendar, after: earlier, notices: shownNotices)
        transcript.hasEarlier = true
        return transcript
    }

    /// The posts the transcript shows, oldest first.
    var posts: [SessionLinkPost] {
        items.compactMap { item in
            if case let .message(message) = item { message.post } else { nil }
        }
    }
}

/// One post with its place in its group.
struct HubTranscriptMessage: Identifiable, Equatable {
    let post: SessionLinkPost
    let position: HubBubblePosition

    var id: String { post.id }
}
