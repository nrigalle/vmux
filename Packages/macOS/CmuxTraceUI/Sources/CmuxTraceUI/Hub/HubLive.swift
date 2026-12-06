import CmuxTrace
import SwiftUI

/// What the app tells the hub live about a team (each member's session, and the warnings it
/// raised), handed down through the environment so that every view that draws a member's state
/// reads the same, with each member's task as the team records it. The host gives it to ``StartupHub`` and ``HubDetailsPage``;
/// it is empty in a hub the app tells nothing, which then reads each member's screen alone.
struct HubLive {
    /// What the app sees a member's session doing, by its terminal; nil when it says nothing.
    var activity: @MainActor (UUID) -> HubMemberActivity? = { _ in nil }
    /// Does a fix for a member (action, member, team); answers why it could not, nil when it
    /// did. Nil where the app gives no fixes: no row then offers one.
    var recover: (@MainActor (HubRecoveryAction, UUID, UUID) -> String?)?
    /// Starts a CTO for a team, by its id, when the team has none; nil where
    /// the app cannot, and the hub then sends him to Details to pick one.
    /// A member's roster label with what the app can fix for it.
    @MainActor
    func staffLabel(of panelID: UUID, in link: SessionLink, waits: [UUID: SessionLinkWait]) -> HubStaffLabel {
        HubStaffLabel.of(
            panelID, in: link, wait: waits[panelID]
        )
    }

    /// The app's fixes for one team's member, nil while the app gives none.
    func recover(_ panelID: UUID, in linkID: UUID) -> (@MainActor (HubRecoveryAction) -> String?)? {
        guard let recover else { return nil }
        return { recover($0, panelID, linkID) }
    }

    /// What a member is doing, as the hub draws it everywhere but the Details table, which
    /// reads its rows: on hold from the instant the person holds its messages.
    @MainActor
    func state(of member: HubMember, waits: [UUID: SessionLinkWait], in link: SessionLink, now: Date = Date()) -> HubMemberState {
        let isTeamPaused = if case .paused = link.state { true } else { false }
        // Let go, or on its way out or back: that is where it stands, with why it failed.
        let staff = staffLabel(of: member.id, in: link, waits: waits)
        guard staff.isOnTeam else {
            var state = HubMemberState.staffed(staff.word)
            state.detail = staff.failure
            return state
        }
        let state = HubMemberState(activity: activity(member.id), wait: member.wait(in: waits), isTeamPaused: isTeamPaused, now: now)
        // A block the app can lift says its cause under the state; its fix is in the row's clicks.
        return state
    }
}

extension EnvironmentValues {
    /// What the app tells the hub live about the team shown.
    @Entry var hubLive = HubLive()
}

/// A moment said the short way: its time today ("14:31"), its day and time before ("4 Oct, 12:31").
enum HubClock {
    /// The moment in the fewest words the person needs, against `now`.
    static func time(_ date: Date, now: Date, format: TraceFormat) -> String {
        let calendar = format.calendar
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: format.locale, calendar: calendar, timeZone: calendar.timeZone))
        guard !calendar.isDate(date, inSameDayAs: now) else { return time }
        let day = date.formatted(Date.FormatStyle(locale: format.locale, calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).day())
        return String.localizedStringWithFormat(String(localized: "trace.hub.dayAndTime", defaultValue: "%1$@, %2$@", bundle: .module), day, time)
    }
}
