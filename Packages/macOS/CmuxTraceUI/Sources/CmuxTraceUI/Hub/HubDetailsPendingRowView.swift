import CmuxFoundation
import SwiftUI

/// A hire on its way in, in the table's own columns under the member that hires it: its name
/// and the level it is hired at, its role, what it is hired to run, who hires it, and whether
/// it is starting, waits for the leads' agreement or did not start. Drawn in greys with a dashed
/// disc that holds only its initials in its color to come, never as a member at work; one that
/// waits for agreement says why it was asked for and who agreed, and offers nothing (the
/// person sees it, the CEO and the CTO decide); one that did not start says why and offers to
/// clear it.
struct HubDetailsPendingRowView: View {
    let row: HubDetailsPendingRow
    let columns: HubDetailsColumns
    /// Whether a hairline closes the row: every row but the last.
    let showsSeparator: Bool
    /// Takes a hire that did not start off the page.
    let clear: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: HubDetailsMetrics.columnSpacing) {
                memberCell
                if let width = columns.role {
                    // In a stack of its own: a hire without a role still keeps the column.
                    ZStack(alignment: .leading) { roleCell }
                        .frame(width: width, alignment: .leading)
                }
                if let width = columns.model {
                    HubDetailsModelCell(name: row.modelName, effort: row.hire.effort, modelID: row.hire.model)
                        .frame(width: width, alignment: .leading)
                }
                if let width = columns.reportsTo {
                    quiet(row.hirerName).frame(width: width, alignment: .leading)
                }
                stateCell
                actionCell
            }
            .padding(.horizontal, HubDetailsMetrics.rowInset)
            .hubDetailsHeight(HubDetailsMetrics.rowHeight)
            if showsSeparator {
                LinkDivider()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilitySentence)
        .accessibilityActions {
            if row.hasFailed {
                Button(Self.clearTitle, action: clear)
            }
        }
    }

    /// The connector, the dashed disc, the name and the level's label. On a narrow table the
    /// role, or why it did not start, is written under the name.
    private var memberCell: some View {
        HStack(spacing: HubDetailsMetrics.memberSpacing) {
            HubDetailsConnector(depth: row.depth)
            HubDetailsPendingAvatar(name: row.hire.name, colorIndex: row.hasFailed ? nil : row.hire.colorIndex)
            if columns.isStacked {
                VStack(alignment: .leading, spacing: 1) {
                    nameLine
                    if let reason = row.reason {
                        reasonLine(reason)
                    } else if !row.hire.role.isEmpty {
                        Text(row.hire.role)
                            .cmuxFont(size: 12)
                            .foregroundStyle(Color.traceSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(row.hire.role)
                    }
                }
            } else {
                nameLine
            }
        }
        .frame(width: columns.member, alignment: .leading)
    }

    /// The name in bold, in a secondary grey: it is nobody's name in the team yet.
    private var nameLine: some View {
        HStack(spacing: HubDetailsMetrics.memberSpacing) {
            Text(row.hire.name)
                .cmuxFont(size: 13, weight: .bold)
                .foregroundStyle(Color.traceSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(row.hire.name)
            if let tag = row.tag {
                HubDetailsTagView(tag: tag)
                    .layoutPriority(1)
            }
        }
    }

    /// The role; for a hire that did not start, why, which matters more than what it was for:
    /// two lines of it, whole in its tooltip.
    @ViewBuilder
    private var roleCell: some View {
        if let reason = row.reason {
            Text(reason)
                .cmuxFont(size: 13)
                .foregroundStyle(Color.traceError)
                .lineSpacing(HubDetailsMetrics.textLineSpacing)
                .lineLimit(2)
                .truncationMode(.tail)
                .help(reason)
        } else if !row.hire.role.isEmpty {
            Text(row.hire.role)
                .cmuxFont(size: 13)
                .foregroundStyle(Color.traceSecondary)
                .lineSpacing(HubDetailsMetrics.textLineSpacing)
                .lineLimit(2)
                .truncationMode(.tail)
                .help(row.hire.role)
        }
    }

    /// Why the hire did not start, on one line under its name, whole in its tooltip.
    private func reasonLine(_ reason: String) -> some View {
        Text(reason)
            .cmuxFont(size: 12)
            .foregroundStyle(Color.traceError)
            .lineLimit(1)
            .truncationMode(.tail)
            .help(reason)
    }

    /// A value of the row in the grey of its other columns.
    private func quiet(_ text: String) -> some View {
        Text(text)
            .cmuxFont(size: 13)
            .foregroundStyle(Color.traceSecondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .help(text)
    }

    /// "Starting" beside a dotted ring, or "Did not start"
    /// in the color of an error beside its mark: a state of the hire, never the look of a member
    /// at work.
    private var stateCell: some View {
        let tint = row.hasFailed ? Color.traceError : Color.traceSecondary
        let symbol = row.hasFailed ? "exclamationmark.circle.fill" : "circle.dotted"
        return VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: HubDetailsMetrics.stateMarkSpacing) {
                Image(systemName: symbol)
                    .cmuxFont(size: 10, weight: .semibold)
                    .foregroundStyle(tint)
                    .fixedSize()
                    .frame(width: HubDetailsMetrics.stateMarkSize, height: HubDetailsMetrics.stateMarkSize)
                ViewThatFits(in: .horizontal) {
                    Text(row.stateWord)
                        .cmuxFont(size: 13)
                        .lineLimit(1)
                    Text(row.stateWord)
                        .cmuxFont(size: HubDetailsMetrics.narrowStateTextSize)
                        .lineLimit(2)
                }
                .foregroundStyle(tint)
                .help(row.reason ?? row.stateWord)
            }
        }
        .frame(width: columns.state, alignment: .leading)
    }

    /// "Clear" for a hire that did not start; nothing while one is starting. The cell keeps
    /// its column either way, so the row's other columns stay under their titles.
    private var actionCell: some View {
        ZStack(alignment: .trailing) {
            if row.hasFailed {
                Button(action: clear) {
                    Text(Self.clearTitle)
                        .cmuxFont(size: 12)
                        .lineLimit(1)
                        .hubDetailsCaptionLine()
                        .hubDetailsHeight(26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(HubDetailsLinkButtonStyle())
                .help(String(localized: "trace.hub.hire.clearHelp", defaultValue: "Take this hire off the list", bundle: .module))
            }
        }
        .fixedSize()
        .frame(width: columns.action, alignment: .trailing)
    }

    private static var clearTitle: String {
        String(localized: "trace.hub.hire.clear", defaultValue: "Clear", bundle: .module)
    }
}

/// What the team's hires may do without asking, in a card at the foot of the page: the choice
/// made when the team started, which the person can change here.
struct HubDetailsHiresCard: View {
    let selection: HubHirePermissions
    let choose: (HubHirePermissions) -> Void

    var body: some View {
        HubHirePermissionsPicker(selection: selection, choose: choose, isCaption: true)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: TraceMetrics.surfaceRadius, style: .continuous).fill(Color.traceSurface))
    }
}
