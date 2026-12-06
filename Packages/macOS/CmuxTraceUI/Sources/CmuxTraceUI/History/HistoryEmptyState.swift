import CmuxFoundation
import SwiftUI

/// What the history shows without rows: reading, nothing recorded, or nothing matching the filters.
struct HistoryEmptyState: View {
    let isLoading: Bool
    let isFiltered: Bool
    let clearFilters: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(message)
                .cmuxFont(size: 12)
                .foregroundStyle(Color.traceTertiary)
            if isFiltered {
                Button(String(localized: "trace.history.clearFilters", defaultValue: "Clear filters", bundle: .module), action: clearFilters)
                    .buttonStyle(.link)
                    .cmuxFont(size: 12)
            }
        }
        .padding(.horizontal, TraceMetrics.headerLeading)
        .padding(.vertical, 16)
    }

    private var message: String {
        if isFiltered {
            return String(localized: "trace.history.noMatch", defaultValue: "No sessions match these filters.", bundle: .module)
        }
        if isLoading {
            return String(localized: "trace.history.loading", defaultValue: "Reading sessions…", bundle: .module)
        }
        return String(localized: "trace.history.empty", defaultValue: "No sessions recorded yet.", bundle: .module)
    }
}
