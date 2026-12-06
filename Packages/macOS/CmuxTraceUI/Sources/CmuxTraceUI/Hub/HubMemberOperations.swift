import CmuxTrace
import SwiftUI

/// The roster's actual state and its two lifecycle controls.
struct HubStaffLabel: Equatable {
    enum Act: Equatable { case letGo, bringBack }
    let word: String
    let acts: [Act]
    let failure: String?

    /// Offers Let go or Bring back from the saved outcome and actual terminal availability.
    static func of(_ panelID: UUID, in link: SessionLink, wait: SessionLinkWait? = nil) -> HubStaffLabel {
        let parking = link.member(inPanel: panelID)?.parking
        switch link.status(of: panelID) {
        case .onTeam:
            let acts: [Act] = wait == .notRunning ? [.bringBack] : link.seat(of: panelID) == nil ? [.letGo] : []
            return HubStaffLabel(word: onTeamWord, acts: acts, failure: nil)
        case .retiring:
            return HubStaffLabel(word: String(localized: "trace.hub.staff.lettingGo", defaultValue: "Letting go", bundle: .module), acts: [], failure: nil)
        case .parked: return HubStaffLabel(word: letGoWord, acts: [.bringBack], failure: nil)
        case .failed:
            if parking?.sessionID == nil, parking?.failedDuring == .bringingBack {
                return HubStaffLabel(word: String(localized: "trace.hub.staff.startFailed", defaultValue: "Start failed", bundle: .module), acts: [.letGo], failure: parking?.failure)
            }
            let start = parking?.failedDuring == .bringingBack
            let word = start ? String(localized: "trace.hub.staff.bringBackFailed", defaultValue: "Bring back failed", bundle: .module)
                : String(localized: "trace.hub.staff.letGoFailed", defaultValue: "Let go failed", bundle: .module)
            return HubStaffLabel(word: word, acts: start ? [.bringBack] : [.letGo], failure: parking?.failure)
        case .ended: return HubStaffLabel(word: String(localized: "trace.hub.staff.ended", defaultValue: "Ended", bundle: .module), acts: [], failure: nil)
        }
    }

    static var onTeamWord: String { String(localized: "trace.hub.staff.onTeam", defaultValue: "On team", bundle: .module) }
    static var letGoWord: String { String(localized: "trace.hub.staff.letGo", defaultValue: "Let go", bundle: .module) }
    var isOnTeam: Bool { word == Self.onTeamWord }

    /// Returns the localized label of the requested lifecycle operation.
    static func title(of act: Act) -> String {
        act == .letGo ? letGoWord : String(localized: "trace.hub.staff.bringBack", defaultValue: "Bring back", bundle: .module)
    }
}

/// Routes both roster controls through the host's shared operation path.
@MainActor
struct HubMemberOperations {
    /// Applies a roster operation through the host, or the pure team model in a preview.
    static func perform(_ act: HubStaffLabel.Act, on panelID: UUID, in link: inout SessionLink, now: Date = Date(), recover: ((HubRecoveryAction) -> String?)? = nil) -> String? {
        if let recover { return recover(act == .letGo ? .letGo : .bringBack) }
        do {
            if act == .letGo { try link.letGo(panelID, by: .owner, why: nil, now: now) }
            else { try link.bringBack(panelID, by: .owner, now: now) }
            return nil
        } catch { return HubErrorWords.sentence(for: error) }
    }

    /// Applies a roster operation through the host with durable team mutations.
    static func perform(_ act: HubStaffLabel.Act, on panelID: UUID, in linkID: UUID, model: TraceLinksModel, recover: ((HubRecoveryAction) -> String?)? = nil) -> String? {
        if let recover { return recover(act == .letGo ? .letGo : .bringBack) }
        do {
            if act == .letGo { try model.letGo(panelID, by: .owner, why: nil) }
            else { try model.bringBack(panelID, by: .owner) }
            return nil
        } catch { return HubErrorWords.sentence(for: error) }
    }
}

/// The roster's Let go and Bring back buttons.
struct HubStaffButton: View {
    let label: HubStaffLabel
    /// Does the act; answers why it did not happen, nil when it did.
    let perform: (HubStaffLabel.Act) -> String?

    @State private var refusal: String?

    /// One plain link per act.
    private var acts: some View {
        ForEach(label.acts, id: \.self) { act in
            Button(HubStaffLabel.title(of: act)) { refusal = perform(act) }
                .buttonStyle(.plain)
                .cmuxFont(size: 12, weight: .medium)
                .foregroundStyle(act == .letGo ? Color.traceSecondary : Color.traceAccentText)
                .fixedSize()
        }
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            if label.acts.isEmpty, !label.isOnTeam {
                Text(label.word)
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceTertiary)
                    .fixedSize()
            }
            if !label.acts.isEmpty {
                // On one line when the column has room ("Retry  Cancel"), else one under the
                // other ("Bring back" over "Let go"): the column's width never depends on them.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { acts }
                    VStack(alignment: .trailing, spacing: 0) { acts }
                }
            }
            // Why the app failed is said once, by the row's state; here only why a click did not.
            if let failure = refusal {
                Text(failure)
                    .cmuxFont(size: 11)
                    .foregroundStyle(Color.traceError)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.trailing)
            }
        }
    }
}
