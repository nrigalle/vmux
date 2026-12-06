import CmuxFoundation
import CmuxTrace
import SwiftUI

/// Who is at work in a conversation, at the foot of its thread: one line, "Tests is working"
/// or "Backend and Tests are working", under the messages and past the discs.
struct HubActivityLine: View {
    /// The conversation's agents that are working, in the link's order.
    let working: [HubMember]

    var body: some View {
        let wordings = HubWorking.wordings(of: working.map(\.member.name))
        HStack(spacing: 8) {
            Circle()
                .fill(Color.traceRunning)
                .frame(width: 7, height: 7)
            // The fullest wording that fits: the names, else how many they are. The last one
            // is cut at its end when even it does not fit.
            ViewThatFits(in: .horizontal) {
                ForEach(wordings, id: \.self) { wording in
                    Text(wording)
                        .cmuxFont(size: 11)
                        .foregroundStyle(Color.traceTertiary)
                        .lineLimit(1)
                }
            }
        }
        .frame(height: HubThreadMetrics.captionLine)
        .padding(.leading, HubThreadMetrics.avatarSize + HubThreadMetrics.avatarGap)
        // Read out in full, whatever the width shows.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(wordings.first ?? "")
    }
}

/// The foot of a thread while some of its members work. It reads what the app tells live of
/// each member itself, so the app's polls redraw this line alone, never the thread.
struct HubWorkingLine: View {
    let summary: HubConversationSummary
    let waits: [UUID: SessionLinkWait]

    @Environment(\.hubLive) private var live

    var body: some View {
        let working = summary.working(waits: waits, activity: live.activity)
        if !working.isEmpty {
            HubActivityLine(working: working)
                .padding(.top, 10)
        }
    }
}

/// A line the thread says in the app's own voice, centred between the messages as the approved
/// design draws "Backend hired Tests · 13:58": who joined, who was hired or left. A caption's
/// grey, never a color of a member or of a state.
struct HubNoticeLine: View {
    let text: String

    var body: some View {
        // On one line in the design's line box wherever it fits; long names take a second
        // line before they are cut.
        ViewThatFits(in: .horizontal) {
            words
                .lineLimit(1)
                .frame(height: HubThreadMetrics.captionLine)
            words
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: HubThreadMetrics.captionLine)
        }
        .frame(maxWidth: .infinity)
    }

    private var words: some View {
        Text(text)
            .cmuxFont(size: 11)
            .foregroundStyle(Color.traceTertiary)
    }
}

/// The day a stretch of a conversation was written on, centered above it as a chip: "Today",
/// "Yesterday", the weekday, then the date.
struct HubDayChip: View {
    /// Any moment of that day.
    let date: Date

    var body: some View {
        Text(TraceFormat().dayTitle(date, now: Date()))
            .cmuxFont(size: 11)
            .foregroundStyle(Color.traceSecondary)
            .frame(height: HubThreadMetrics.captionLine)
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 10, style: .circular).fill(Color.traceControl))
            .frame(maxWidth: .infinity)
            .accessibilityAddTraits(.isHeader)
    }
}
