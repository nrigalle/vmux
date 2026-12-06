import CmuxFoundation
import CmuxTrace
import SwiftUI

extension Color {
    /// The identity colors of a team's members, as RGB values in dark and light appearances. A
    /// member takes the one of the place it was given when it joined and keeps it for good;
    /// past the tenth they are used again.
    ///
    /// The first five are the approved design's. The five after them have the same weight (the
    /// same lightness and chroma in OKLCH: 0.83 and 0.10 in dark, 0.45 and what the screen can
    /// show in light) at the hues left free between the first five and the state colors: sky,
    /// orchid, straw, periwinkle, mint. None of the ten is a state color (the blue of what is
    /// for the person, the amber of what needs them, the green and red of results): a member's
    /// color says who speaks, never how it is doing. Each reads at 4.7:1 or better on every
    /// ground a name or initials sit on, in both appearances (`tools/colors.py` in the hub
    /// worker's copy works them out; `HubColorTests` holds them to it).
    private static let memberPalette: [(dark: UInt32, light: UInt32)] = [
        (0xD1B9FF, 0x623E96),
        (0x6FDCDB, 0x006465),
        (0xF9ADD0, 0x8A2B60),
        (0xBCDC83, 0x495E16),
        (0xFEB391, 0x853E19),
        (0x78D6F6, 0x005F76),
        (0xE9B1EB, 0x77397B),
        (0xD6C97B, 0x625601),
        (0xB7C4FE, 0x434C99),
        (0x7BDDC4, 0x066453),
    ]

    /// How many identity colors there are; a member past the last takes the first again.
    static var memberColorCount: Int { memberPalette.count }

    private static func memberEntry(_ index: Int) -> (dark: UInt32, light: UInt32) {
        memberPalette[((index % memberPalette.count) + memberPalette.count) % memberPalette.count]
    }

    /// A member's color, for its name and its initials.
    /// - Parameter index: The member's place among the colors (`colorIndex`).
    static func traceMember(_ index: Int) -> Color {
        let entry = memberEntry(index)
        return Color(dark: entry.dark, light: entry.light)
    }

    /// The tint a member's disc lays over the hub's surface: 24 % of its color in dark, 20 % in
    /// light, where 24 % would leave the second member's initials just under 4.5:1.
    static func traceMemberTint(_ index: Int) -> Color {
        let entry = memberEntry(index)
        return Color(dark: entry.dark, light: entry.light, darkAlpha: 0.24, lightAlpha: 0.20)
    }

    /// The quiet dot of a conversation where agents wrote among themselves. The muted grey in
    /// dark; a darker one in light, where the muted grey reads at 2.5:1 on the panel and this
    /// one at 3.1:1.
    static let traceHubActivity = Color(dark: 0x8C939E, light: 0x878E99)
}

/// A member's disc: its initials in its color on a tint of that color.
///
/// Beside what a member wrote the disc is always in its color, also once it left the team.
/// Where discs say who is in a conversation (``saysWhoIsThere``), a member that left is drawn
/// in grey: it was there, and is not any more.
struct HubAvatar: View {
    let member: HubMember
    var size: CGFloat = 26
    /// Whether the disc stands for the member's presence, not for something it wrote.
    var saysWhoIsThere = false

    var body: some View {
        let isGone = saysWhoIsThere && !member.isCurrent
        Text(HubInitials.of(member.member.name))
            .cmuxFont(size: Self.initialsSize(forDisc: size), weight: .bold)
            .foregroundStyle(isGone ? Color.traceTertiary : Color.traceMember(member.index))
            .frame(width: size, height: size)
            // Opaque under its tint, so a disc laid over another hides it.
            .background {
                ZStack {
                    Circle().fill(Color.traceSurface)
                    Circle().fill(isGone ? Color.traceControl : Color.traceMemberTint(member.index))
                }
            }
            .accessibilityLabel(member.member.name)
    }

    /// The size of the initials for a disc's diameter, in points: the approved design's at the
    /// four diameters the hub draws (9 at 24, 10 at 26, 11 at 30, 13 at 40).
    static func initialsSize(forDisc size: CGFloat) -> CGFloat {
        switch size {
        case ..<25: 9
        case ..<28: 10
        case ..<36: 11
        default: 13
        }
    }
}

extension View {
    /// The ring that parts a disc from the one it overlaps: 2 pt of the hub's surface, drawn
    /// outside the disc so the disc keeps its size.
    func hubAvatarRing() -> some View {
        overlay(Circle().stroke(Color.traceSurface, lineWidth: 2).padding(-1))
    }
}

/// The two letters a member's disc shows, apart from the view so they are plain values to test.
enum HubInitials {
    /// The first letter of each of the name's first two words, or the name's first two letters.
    static func of(_ name: String) -> String {
        let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        if words.count >= 2, let first = words[0].first, let second = words[1].first {
            return String([first, second]).uppercased()
        }
        return String((words.first ?? Substring(name)).prefix(2)).uppercased()
    }
}

/// Who is in a conversation, at a glance, in the 40 pt square a row of the chat list gives it:
/// one member's disc, two or three discs overlapped, two and how many more, or one plain disc
/// for the whole team.
struct HubAvatarCluster: View {
    let members: [HubMember]
    /// Whether the conversation holds the whole team: one disc stands for everyone.
    var isEveryone = false
    /// Side of the square the cluster fits in.
    var size: CGFloat = 40

    var body: some View {
        if isEveryone || members.isEmpty {
            HubPeopleShape()
                .stroke(Color.traceSecondary, style: StrokeStyle(lineWidth: 1.2 * size / 40, lineCap: .round, lineJoin: .round))
                .frame(width: size / 2, height: size * 0.35)
                .frame(width: size, height: size)
                .background(Circle().fill(Color.traceControl))
                .accessibilityHidden(true)
        } else {
            switch members.count {
            case 1:
                HubAvatar(member: members[0], size: size, saysWhoIsThere: true)
            case 2:
                // Two discs of 26 on a diagonal, 2 pt inside the square above and below.
                ZStack {
                    HubAvatar(member: members[0], size: size * 0.65, saysWhoIsThere: true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    HubAvatar(member: members[1], size: size * 0.65, saysWhoIsThere: true)
                        .hubAvatarRing()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
                .padding(.vertical, size * 0.05)
                .frame(width: size, height: size)
            default:
                // Three discs of 24: top left, top right 4 pt lower, and one under them 8 pt in.
                ZStack {
                    HubAvatar(member: members[0], size: size * 0.6, saysWhoIsThere: true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    HubAvatar(member: members[1], size: size * 0.6, saysWhoIsThere: true)
                        .hubAvatarRing()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(.top, size * 0.1)
                    third
                        .hubAvatarRing()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        .padding(.leading, size * 0.2)
                }
                .frame(width: size, height: size)
            }
        }
    }

    /// The third disc: the third member, or how many more there are past two.
    @ViewBuilder
    private var third: some View {
        if members.count == 3 {
            HubAvatar(member: members[2], size: size * 0.6, saysWhoIsThere: true)
        } else {
            Text("+\(members.count - 2)")
                .cmuxFont(size: size * 0.22, weight: .bold)
                .foregroundStyle(Color.traceSecondary)
                .frame(width: size * 0.6, height: size * 0.6)
                .background(Circle().fill(Color.traceControl))
        }
    }
}

/// Members' discs in a row, each overlapping the one before: the head of a conversation.
struct HubAvatarRow: View {
    let members: [HubMember]
    var size: CGFloat = 26
    /// How many discs show before "+N".
    var limit = 5

    var body: some View {
        // Each disc covers 8 pt of the one before, at 26 pt.
        HStack(spacing: -size * 4 / 13) {
            ForEach(members.prefix(limit)) { member in
                HubAvatar(member: member, size: size, saysWhoIsThere: true)
                    .hubAvatarRing()
            }
            if members.count > limit {
                Text("+\(members.count - limit)")
                    .cmuxFont(size: size * 0.36, weight: .bold)
                    .foregroundStyle(Color.traceSecondary)
                    .frame(width: size, height: size)
                    .background(Circle().fill(Color.traceControl))
                    .hubAvatarRing()
            }
        }
    }
}
