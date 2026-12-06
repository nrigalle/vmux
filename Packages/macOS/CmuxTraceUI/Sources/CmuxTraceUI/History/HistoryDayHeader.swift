import CmuxFoundation
import SwiftUI

/// A day's header in History: `Today`, `Yesterday` or the date, pinned while its sessions scroll
/// under it, on a material that takes the sidebar's own color.
struct HistoryDayHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .cmuxFont(size: 11, weight: .semibold)
            .foregroundStyle(Color.traceSecondary)
            .padding(.leading, 18)
            .frame(maxWidth: .infinity, minHeight: 24, maxHeight: 24, alignment: .leading)
            .background(.bar)
            .accessibilityAddTraits(.isHeader)
    }
}
