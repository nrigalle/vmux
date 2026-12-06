import CmuxFoundation
import SwiftUI

extension HubHirePermissions {
    /// What the choice is about, above its two answers.
    static var heading: String {
        String(localized: "trace.hub.hires.heading", defaultValue: "Launch mode", bundle: .module)
    }

    /// The answer, read after the heading: "Hires start like my own sessions".
    var title: String {
        switch self {
        case .withoutAsking: String(localized: "trace.hub.hires.likeOwn", defaultValue: "Without asking", bundle: .module)
        case .askFirst: String(localized: "trace.hub.hires.askFirst", defaultValue: "Asks first", bundle: .module)
        }
    }

    /// What the answer means, in one line under it.
    var meaning: String {
        switch self {
        case .withoutAsking:
            String(localized: "trace.hub.hires.likeOwnMeaning", defaultValue: "New team agents run without asking for permissions.", bundle: .module)
        case .askFirst:
            String(localized: "trace.hub.hires.askFirstMeaning", defaultValue: "New team agents ask before actions that need permission.", bundle: .module)
        }
    }
}

/// What the team's hires may do without asking, as the person chooses it: two answers, each
/// with what it means in one line. In the window that starts a team and on its Details page.
struct HubHirePermissionsPicker: View {
    let selection: HubHirePermissions
    let choose: (HubHirePermissions) -> Void
    /// Whether the heading is drawn as a card's caption (Details) or as a form's label (the
    /// window that starts a team).
    var isCaption = false
    /// Whether the choice takes one line, with what the chosen answer means under it: in the
    /// window that starts a team, where the room belongs to the sessions. The other answer
    /// says what it means in its tooltip, and under the line once it is chosen.
    var isCompact = false

    var body: some View {
        if isCompact {
            compact
        } else {
            full
        }
    }

    /// The heading and the two answers on one line, then what the chosen one means.
    private var compact: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 16) {
                Text(HubHirePermissions.heading)
                    .cmuxFont(size: 13, weight: .semibold)
                    .foregroundStyle(Color.traceText)
                    .accessibilityAddTraits(.isHeader)
                ForEach(HubHirePermissions.allCases) { option in
                    Button {
                        choose(option)
                    } label: {
                        HubHirePermissionsRow(option: option, isSelected: option == selection, showsMeaning: false)
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help(option.meaning)
                    .accessibilityLabel(option.title)
                    .accessibilityValue(option.meaning)
                    .accessibilityAddTraits(option == selection ? .isSelected : [])
                }
            }
            .frame(height: 20)
            Text(selection.meaning)
                .cmuxFont(size: 12)
                .foregroundStyle(Color.traceSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(height: 16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The heading, then each answer over what it means.
    private var full: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(HubHirePermissions.heading)
                .cmuxFont(size: isCaption ? 12 : 13, weight: .semibold)
                .foregroundStyle(isCaption ? Color.traceSecondary : Color.traceText)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(HubHirePermissions.allCases) { option in
                    Button {
                        choose(option)
                    } label: {
                        HubHirePermissionsRow(option: option, isSelected: option == selection)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(option.title)
                    .accessibilityValue(option.meaning)
                    .accessibilityAddTraits(option == selection ? .isSelected : [])
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One answer: its mark, its words, and what it means under them.
private struct HubHirePermissionsRow: View {
    let option: HubHirePermissions
    let isSelected: Bool
    /// False where the answers share one line: what the chosen one means is said under it.
    var showsMeaning = true

    @State private var isHovering = false

    /// Side of the round mark, in points.
    private static let markSize: CGFloat = 14

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ZStack {
                Circle()
                    .strokeBorder(isSelected ? Color.tracePrimaryFill : (isHovering ? Color.traceSecondary : Color.traceMuted), lineWidth: 1.5)
                if isSelected {
                    Circle()
                        .fill(Color.tracePrimaryFill)
                        .padding(3.5)
                }
            }
            .frame(width: Self.markSize, height: Self.markSize)
            // On the first line of the words beside it.
            .padding(.top, 1.5)
            VStack(alignment: .leading, spacing: 1) {
                Text(option.title)
                    .cmuxFont(size: 13)
                    .foregroundStyle(Color.traceText)
                    .lineLimit(1)
                if showsMeaning {
                    Text(option.meaning)
                        .cmuxFont(size: 12)
                        .foregroundStyle(Color.traceSecondary)
                        // One line wherever there is the room; a narrow page wraps it, never cuts it.
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: showsMeaning ? .infinity : nil, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
    }
}
