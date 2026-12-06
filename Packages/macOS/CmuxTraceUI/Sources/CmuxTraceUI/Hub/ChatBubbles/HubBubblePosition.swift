// Copied from ChatBubbles (https://github.com/halilozel1903/ChatBubbles, commit ae35828,
// Sources/ChatBubbles/Logic/BubblePosition.swift), trimmed to what the hub uses.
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

import CoreGraphics

/// Where a bubble sits in a group of consecutive messages from the same sender.
///
/// The position decides the corner radii (bubbles that touch get tighter corners on the sender's
/// side), the tail (only the last bubble of a group has one), the sender's name (above the first)
/// and the avatar (next to the last).
enum HubBubblePosition: String, Hashable, Sendable {
    /// A group of one message.
    case single
    /// The first of several messages.
    case first
    /// Neither first nor last.
    case middle
    /// The last of several messages.
    case last

    init(continuesPrevious: Bool, continuesNext: Bool) {
        switch (continuesPrevious, continuesNext) {
        case (false, false): self = .single
        case (false, true): self = .first
        case (true, true): self = .middle
        case (true, false): self = .last
        }
    }

    /// `single` or `first`: the bubble starts a group.
    var isGroupStart: Bool { self == .single || self == .first }

    /// `single` or `last`: the bubble ends a group, gets the tail and the avatar.
    var isGroupEnd: Bool { self == .single || self == .last }
}

/// Which side of the conversation a bubble is on: `trailing` for the person's own messages.
enum HubBubbleSide: Hashable, Sendable {
    case leading
    case trailing
}

/// The four corner radii of a bubble.
struct HubBubbleCorners: Hashable, Sendable {
    var topLeading: CGFloat
    var topTrailing: CGFloat
    var bottomLeading: CGFloat
    var bottomTrailing: CGFloat

    init(topLeading: CGFloat, topTrailing: CGFloat, bottomLeading: CGFloat, bottomTrailing: CGFloat) {
        self.topLeading = topLeading
        self.topTrailing = topTrailing
        self.bottomLeading = bottomLeading
        self.bottomTrailing = bottomTrailing
    }

    /// The corners for a bubble at `position`: `radius` everywhere, except `groupedRadius` on the
    /// sender's side where the bubble touches the one above or below.
    init(position: HubBubblePosition, isOutgoing: Bool, radius: CGFloat, groupedRadius: CGFloat) {
        let senderTop = position.isGroupStart ? radius : groupedRadius
        let senderBottom = position.isGroupEnd ? radius : groupedRadius
        if isOutgoing {
            self.init(topLeading: radius, topTrailing: senderTop, bottomLeading: radius, bottomTrailing: senderBottom)
        } else {
            self.init(topLeading: senderTop, topTrailing: radius, bottomLeading: senderBottom, bottomTrailing: radius)
        }
    }

    /// Leading and trailing swapped.
    var mirrored: HubBubbleCorners {
        HubBubbleCorners(topLeading: topTrailing, topTrailing: topLeading, bottomLeading: bottomTrailing, bottomTrailing: bottomLeading)
    }

    /// Every radius limited to `limit`, so the corners of a small bubble never overlap.
    func clamped(to limit: CGFloat) -> HubBubbleCorners {
        let limit = max(0, limit)
        return HubBubbleCorners(
            topLeading: min(max(0, topLeading), limit),
            topTrailing: min(max(0, topTrailing), limit),
            bottomLeading: min(max(0, bottomLeading), limit),
            bottomTrailing: min(max(0, bottomTrailing), limit)
        )
    }
}
