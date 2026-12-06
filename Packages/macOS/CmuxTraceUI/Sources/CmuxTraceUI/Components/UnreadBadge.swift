import CmuxFoundation
import SwiftUI

/// cmux's unread notification badge: a filled circle with the count, one per unread notice.
struct UnreadBadge: View {
    /// How large the badge is drawn.
    enum Size {
        /// 16 pt, for the sidebar's rows.
        case compact
        /// 18 pt with bolder digits, for the hub's chat list.
        case hub
    }

    let count: Int
    var size: Size = .compact

    var body: some View {
        Text(count, format: .number)
            .cmuxFont(size: size == .hub ? 11 : 10, weight: size == .hub ? .bold : .semibold, monospacedDigit: true)
            .foregroundStyle(Color.white)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, horizontalPadding)
            .frame(minWidth: diameter, minHeight: diameter)
            .background(Capsule().fill(Color.tracePrimaryFill))
            .accessibilityLabel(String.localizedStringWithFormat(
                String(localized: "trace.workspace.unread", defaultValue: "%lld unread", bundle: .module),
                Int64(count)
            ))
    }

    private var diameter: CGFloat {
        size == .hub ? 18 : 16
    }

    /// Room at the sides of a count of two digits or more; one digit sits in a circle.
    private var horizontalPadding: CGFloat {
        guard count > 9 else { return 0 }
        return size == .hub ? 5 : 4
    }
}
