import CmuxFoundation
import CmuxTrace
import SwiftUI

/// What the window that starts a VAS holds: the brief and what the team's hires may do. The
/// seats are the app's, never the person's to fill.
struct TeamStartDraft: Equatable {
    /// What the team works on: both seats start on it.
    var brief = ""
    /// What the team's hires may do without asking.
    var hires: HubHirePermissions = .withoutAsking
    /// The team's short project name (wave L, his words of 7 Oct 16:45): its sessions are
    /// named "<project>_CEO", "<project>_CTO". Prefilled from the workspace, editable.
    var projectName = ""

    /// The project name suggested for a workspace: its title made a name, unique among the
    /// live teams' names, ignoring case.
    static func suggestedProjectName(workspaceName: String, taken: [String]) -> String {
        SessionLinkProjectName.suggested(from: workspaceName, taken: taken)
    }

    /// Why the project name cannot be used, nil when it can: empty, too long or with other
    /// characters than letters, digits, "-" and ".", or another live team's (ignoring case).
    /// The same rules as the team's own (`SessionLinkProjectName`), said before Start.
    func projectNameRefusal(taken: [String]) -> String? {
        let name = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return String(localized: "trace.hub.vas.projectEmpty", defaultValue: "Give the project a name.", bundle: .module) }
        let allowed = name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." }
        guard allowed, name.count <= SessionLinkProjectName.maxLength else {
            return String.localizedStringWithFormat(
                String(localized: "trace.hub.vas.projectInvalid", defaultValue: "Use letters, digits, - and . only, up to %lld.", bundle: .module), Int64(SessionLinkProjectName.maxLength)
            )
        }
        if let other = taken.first(where: { $0.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) {
            return String.localizedStringWithFormat(String(localized: "trace.hub.vas.projectTaken", defaultValue: "Another team is called %@.", bundle: .module), other)
        }
        return nil
    }

    /// Whether Start can be pressed with these live teams' names taken: a brief and a name.
    func canStart(taken: [String]) -> Bool {
        canStart && projectNameRefusal(taken: taken) == nil
    }

    /// The brief without the blank lines and spaces around it.
    var trimmedBrief: String {
        brief.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether Start can be pressed: the CEO and the CTO start on the brief, and without one
    /// they would sit idle.
    var canStart: Bool {
        !trimmedBrief.isEmpty
    }

    /// What the window says while the app starts the seats.
    static var startingText: String {
        String(localized: "trace.hub.vas.starting", defaultValue: "Starting the CEO and the CTO…", bundle: .module)
    }

    /// The window's main button.
    static var startTitle: String {
        String(localized: "trace.link.create", defaultValue: "Start team", bundle: .module)
    }

    /// The main button after a failed start: Retry when the team folder could not be made (the
    /// model refused the start, nothing was started; once he fixed it, one click starts again
    /// with the same choices), else Start team.
    static func startTitle(after refusal: String?) -> String {
        guard let refusal, refusal.hasPrefix(SessionLink.teamFolderReasonStart) else { return startTitle }
        return String(localized: "trace.hub.vas.retry", defaultValue: "Retry", bundle: .module)
    }
}

/// Starts a VAS (6 Oct 12:07): the brief, what the team's hires may do, and the two seats
/// the app creates, shown as they will be and not chosen here. Start hands both choices to the
/// app, which starts the CEO and the CTO in panes of their own; the window waits with a word
/// for it, then closes on the new team, or stays as the person left it with the reason in plain
/// words.
struct TeamStartSheet: View {
    /// Layout from the design, in points.
    private enum Metrics {
        static let width: CGFloat = 560
        static let briefHeight: CGFloat = 96
        static let seatRowHeight: CGFloat = 52
    }

    /// The workspace the team starts in, named in the header.
    let workspaceName: String
    /// The seats the app creates, in their order: the CEO, then the CTO.
    let seats: [HubVASSeat]
    /// Starts the team with the brief and the hires' rights; answers why it did not, nil when it
    /// did. The window is then closed by whoever presents it.
    let start: @MainActor (_ brief: String, _ hires: HubHirePermissions, _ projectName: String) async -> String?
    /// The project names of the live teams: a new one must differ from each.
    let takenNames: [String]
    /// Closes the window without starting anything.
    let cancel: () -> Void

    @State private var draft: TeamStartDraft
    /// Whether the app is starting the seats: nothing can be changed or pressed until it answers.
    @State private var isStarting: Bool
    /// Why the last start failed, until the person changes what they entered.
    @State private var refusal: String?
    @FocusState private var isBriefFocused: Bool

    /// - Parameters:
    ///   - draft, isStarting, refusal: The window as the person left it, for a window drawn in
    ///     one of its states; it opens empty otherwise.
    init(
        workspaceName: String, seats: [HubVASSeat] = HubVASSeat.standard,
        start: @escaping @MainActor (String, HubHirePermissions, String) async -> String?, cancel: @escaping () -> Void,
        takenNames: [String] = [], draft: TeamStartDraft = TeamStartDraft(), isStarting: Bool = false, refusal: String? = nil
    ) {
        self.workspaceName = workspaceName
        self.seats = seats
        self.start = start
        self.cancel = cancel
        self.takenNames = takenNames
        var draft = draft
        // Prefilled from the workspace's name, which he may change.
        if draft.projectName.isEmpty { draft.projectName = TeamStartDraft.suggestedProjectName(workspaceName: workspaceName, taken: takenNames) }
        _draft = State(initialValue: draft)
        _isStarting = State(initialValue: isStarting)
        _refusal = State(initialValue: refusal)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            projectName.padding(.top, 18)
            brief.padding(.top, 18)
            seatsSection.padding(.top, 18)
            HubHirePermissionsPicker(selection: draft.hires, choose: { draft.hires = $0 }, isCompact: true)
                .padding(.top, 18)
                .disabled(isStarting)
            footer.padding(.top, 20)
        }
        .padding(20)
        .frame(width: Metrics.width, alignment: .topLeading)
        .background(Color.traceSurface)
        .onAppear { if !isStarting { isBriefFocused = true } }
        // The reason was about what the window held when Start was pressed.
        .onChange(of: draft) { _, _ in refusal = nil }
        // Escape leaves only while nothing is starting: the app's answer is the window's to show.
        .interactiveDismissDisabled(isStarting)
    }

    /// The window's title and the workspace it starts the team in.
    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(localized: "trace.link.title", defaultValue: "Start a team", bundle: .module))
                .cmuxFont(size: 15, weight: .semibold)
                .foregroundStyle(Color.traceText)
            Text(String.localizedStringWithFormat(String(localized: "trace.link.workspace", defaultValue: "Workspace: %@", bundle: .module), workspaceName))
                .cmuxFont(size: 12)
                .foregroundStyle(Color.traceSecondary)
                .lineLimit(1)
        }
    }

    /// The project's short name, which every session of the team starts with.
    private var projectName: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(localized: "trace.hub.vas.project", defaultValue: "Project name", bundle: .module))
                .cmuxFont(size: 13, weight: .semibold)
                .foregroundStyle(Color.traceText)
                .accessibilityAddTraits(.isHeader)
            TextField("", text: $draft.projectName, prompt: Text(workspaceName))
                .textFieldStyle(.plain)
                .cmuxFont(size: 13)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.traceField))
                .disabled(isStarting)
                .accessibilityLabel(String(localized: "trace.hub.vas.project", defaultValue: "Project name", bundle: .module))
            if let refusal = draft.projectNameRefusal(taken: takenNames) {
                Text(refusal)
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceError)
            } else {
                Text(String.localizedStringWithFormat(
                    String(localized: "trace.hub.vas.projectHint", defaultValue: "Its sessions are named %1$@_CEO, %1$@_CTO and so on.", bundle: .module),
                    draft.projectName.trimmingCharacters(in: .whitespacesAndNewlines)
                ))
                .cmuxFont(size: 12)
                .foregroundStyle(Color.traceTertiary)
            }
        }
    }

    /// The brief, which both seats start on.
    private var brief: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(localized: "trace.hub.vas.brief", defaultValue: "Brief", bundle: .module))
                .cmuxFont(size: 13, weight: .semibold)
                .foregroundStyle(Color.traceText)
                .accessibilityAddTraits(.isHeader)
            SessionLinkTextBox(
                text: $draft.brief,
                prompt: String(localized: "trace.hub.vas.briefPrompt", defaultValue: "What should the team do? The CEO and the CTO plan it from here.", bundle: .module),
                isFocused: isBriefFocused
            )
            .focused($isBriefFocused)
            .frame(height: Metrics.briefHeight)
            .disabled(isStarting)
        }
    }

    /// The seats the app creates, read-only, in a card, then what happens to them.
    private var seatsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(localized: "trace.hub.vas.seatsHeading", defaultValue: "The team starts with", bundle: .module))
                .cmuxFont(size: 13, weight: .semibold)
                .foregroundStyle(Color.traceText)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(seats) { seat in
                    TeamStartSeatRow(seat: seat)
                        .frame(minHeight: Metrics.seatRowHeight)
                    if seat.id != seats.last?.id {
                        LinkDivider().padding(.leading, 12)
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous).fill(Color.traceField))
            .overlay(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous).strokeBorder(Color.traceSeparator, lineWidth: 1))
            Text(String(localized: "trace.hub.vas.seatsNote", defaultValue: "Each starts in a pane of its own with the brief. They hire the rest of the team.", bundle: .module))
                .cmuxFont(size: 12)
                .foregroundStyle(Color.traceTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The reason a start failed, or the word for the app's work while it starts the seats,
    /// then Cancel and Start.
    private var footer: some View {
        HStack(spacing: 8) {
            if isStarting {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(TeamStartDraft.startingText)
                        .cmuxFont(size: 12)
                        .foregroundStyle(Color.traceSecondary)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            } else if let refusal {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .cmuxFont(size: 11, weight: .semibold)
                    Text(refusal)
                        .cmuxFont(size: 12)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Color.traceError)
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 8)
            Button(String(localized: "trace.addWorkspace.cancel", defaultValue: "Cancel", bundle: .module), action: cancel)
                .buttonStyle(TraceButtonStyle(kind: .secondary))
                .keyboardShortcut(.cancelAction)
                .disabled(isStarting)
            Button(TeamStartDraft.startTitle(after: refusal), action: pressStart)
                .buttonStyle(TraceButtonStyle(kind: .primary))
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!draft.canStart(taken: takenNames) || isStarting)
        }
        .frame(minHeight: 28)
    }

    /// Hands the window's choices to the app and waits for its answer: a failure keeps the
    /// window as it is, with why.
    private func pressStart() {
        guard draft.canStart(taken: takenNames), !isStarting else { return }
        isStarting = true
        refusal = nil
        // Nothing can be typed while the app works: the brief gives the keyboard back.
        isBriefFocused = false
        let chosen = draft
        Task { @MainActor in
            let reason = await start(chosen.trimmedBrief, chosen.hires, chosen.projectName.trimmingCharacters(in: .whitespacesAndNewlines))
            isStarting = false
            refusal = reason
            if reason != nil { isBriefFocused = true }
        }
    }
}

/// One seat the app creates: its title as a label, the model and rights it starts with, and what
/// it does under them. Read-only: the seats are the app's.
struct TeamStartSeatRow: View {
    /// The seat as the app creates it.
    let seat: HubVASSeat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(seat.title)
                .cmuxFont(size: 11, weight: .semibold)
                .foregroundStyle(Color.traceText)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.traceControl))
                .frame(width: 44, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(seat.line)
                    .cmuxFont(size: 13)
                    .foregroundStyle(Color.traceText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(seat.role)
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }
}
