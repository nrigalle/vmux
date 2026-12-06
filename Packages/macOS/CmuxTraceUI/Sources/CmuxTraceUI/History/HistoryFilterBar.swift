import CmuxFoundation
import CmuxTrace
import SwiftUI

/// Search, then the period, a Filters menu for provider and folder with the count of those in use,
/// and the pinned-only toggle.
struct HistoryFilterBar: View {
    /// Width of the Filters button.
    private static let filtersWidth: CGFloat = 84

    @Binding var filter: HistoryFilter
    let folders: [HistoryFolder]

    var body: some View {
        VStack(spacing: 8) {
            TraceSearchField(
                text: $filter.searchText,
                prompt: String(localized: "trace.history.search", defaultValue: "Search sessions", bundle: .module),
                clearHelp: String(localized: "trace.history.clearSearch", defaultValue: "Clear search", bundle: .module)
            )
            .frame(height: 30)
            HStack(spacing: 6) {
                TracePopupMenu(
                    options: dateOptions,
                    selection: $filter.dateRange,
                    accessibilityTitle: String(localized: "trace.history.dateFilter", defaultValue: "Date", bundle: .module),
                    fillsWidth: true
                )
                filtersMenu
                TraceIconButton(
                    systemImage: filter.pinnedOnly ? "star.fill" : "star",
                    help: String(localized: "trace.history.pinnedOnly", defaultValue: "Pinned only", bundle: .module),
                    size: TraceMetrics.controlHeight,
                    isOn: filter.pinnedOnly
                ) {
                    filter.pinnedOnly.toggle()
                }
            }
        }
        .padding(.horizontal, TraceMetrics.controlInset)
    }

    /// Provider and folder choices in one menu; its label counts the ones narrowing the list.
    private var filtersMenu: some View {
        let active = (filter.provider == nil ? 0 : 1) + (filter.folder == nil ? 0 : 1)
        return Menu {
            Picker(String(localized: "trace.history.providerFilter", defaultValue: "Provider", bundle: .module), selection: $filter.provider) {
                ForEach(providerOptions) { option in Text(option.title).tag(option.value) }
            }
            .pickerStyle(.inline)
            Picker(String(localized: "trace.history.folderFilter", defaultValue: "Folder", bundle: .module), selection: $filter.folder) {
                ForEach(folderOptions) { option in Text(option.title).tag(option.value) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 5) {
                Text(String(localized: "trace.history.filters", defaultValue: "Filters", bundle: .module))
                    .lineLimit(1)
                if active > 0 {
                    Text(active, format: .number)
                        .cmuxFont(size: 11, weight: .semibold, monospacedDigit: true)
                        .foregroundStyle(Color.white)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(Circle().fill(Color.tracePrimaryFill))
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .cmuxFont(size: 9, weight: .semibold)
                    .foregroundStyle(Color.traceTertiary)
            }
            .cmuxFont(size: 12, weight: .medium)
            .foregroundStyle(Color.traceText)
            .padding(.leading, 10)
            .padding(.trailing, 8)
            .frame(width: Self.filtersWidth, height: TraceMetrics.controlHeight)
            .background(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous).fill(Color.traceControl))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(String(localized: "trace.history.filters", defaultValue: "Filters", bundle: .module))
        .accessibilityValue(active > 0
            ? String.localizedStringWithFormat(String(localized: "trace.history.filtersActive", defaultValue: "%lld active", bundle: .module), Int64(active))
            : "")
    }

    private var dateOptions: [TracePopupMenu<HistoryDateRange>.Option] {
        [
            .init(value: .anyTime, title: String(localized: "trace.history.date.all", defaultValue: "All time", bundle: .module)),
            .init(value: .today, title: String(localized: "trace.history.date.today", defaultValue: "Today", bundle: .module)),
            .init(
                value: .last7Days,
                title: String(localized: "trace.history.date.week", defaultValue: "Last 7 days", bundle: .module),
                shortTitle: String(localized: "trace.history.date.weekShort", defaultValue: "7 days", bundle: .module)
            ),
            .init(
                value: .last30Days,
                title: String(localized: "trace.history.date.month", defaultValue: "Last 30 days", bundle: .module),
                shortTitle: String(localized: "trace.history.date.monthShort", defaultValue: "30 days", bundle: .module)
            ),
        ]
    }

    private var providerOptions: [TracePopupMenu<SessionProvider?>.Option] {
        [.init(
            value: nil,
            title: String(localized: "trace.history.provider.all", defaultValue: "All providers", bundle: .module),
            shortTitle: String(localized: "trace.history.provider.allShort", defaultValue: "All", bundle: .module)
        )]
            + SessionProvider.allCases.map { .init(value: $0, title: $0.displayName) }
    }

    private var folderOptions: [TracePopupMenu<String?>.Option] {
        [.init(
            value: nil,
            title: String(localized: "trace.history.folder.all", defaultValue: "All folders", bundle: .module),
            shortTitle: String(localized: "trace.history.folder.allShort", defaultValue: "Folder", bundle: .module)
        )]
            + folders.map { .init(value: $0.path, title: $0.label) }
    }
}
