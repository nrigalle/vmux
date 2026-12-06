import CmuxTrace
import Foundation

/// The small label after a member's name: its level, Lead, Technical lead or Worker, the three
/// there are; "CEO" and "CTO" for the leads with a seat.
enum HubDetailsTag: Equatable {
    /// The lead that agrees plans with the CTO and reports to the person.
    case ceo
    /// The lead that runs the technical leads.
    case cto
    case technicalLead
    case worker

    /// The label's word: the team's own word for the seat or the level (``SessionLinkSeat/title``,
    /// ``SessionLinkRole/title``), so that the person reads what every agent is told; a level
    /// starts with a capital, as a label does.
    var text: String {
        switch self {
        case .ceo: SessionLinkSeat.ceo.title
        case .cto: SessionLinkSeat.cto.title
        case .technicalLead: Self.label(SessionLinkRole.technicalLead.title)
        case .worker: Self.label(SessionLinkRole.worker.title)
        }
    }

    /// A level's title as a label: "technical lead" reads "Technical lead".
    private static func label(_ title: String) -> String {
        title.prefix(1).uppercased() + title.dropFirst()
    }

    /// The label of a level; a member without one is a worker.
    init(rank: SessionLinkRole?) {
        switch rank {
        case .ceo?: self = .ceo
        case .cto?: self = .cto
        case .technicalLead?: self = .technicalLead
        case .worker?, nil: self = .worker
        }
    }

    /// The label of a level in the team as the person reads it.
    init(level: HubLevel) {
        switch level {
        case .ceo: self = .ceo
        case .cto: self = .cto
        case .technicalLead: self = .technicalLead
        case .worker: self = .worker
        }
    }

    /// The label of a seat, nil when the member's own name already says it: the label would
    /// only say the name twice.
    static func seat(_ seat: HubDetailsTag, name: String) -> HubDetailsTag? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.compare(seat.text, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame ? nil : seat
    }
}

/// One member's row on the Details page, as plain values.
struct HubDetailsRow: Identifiable, Equatable {
    /// The member with the color the team gave it.
    let member: HubMember
    /// How many members stand above it in its reporting line; the row is indented that much.
    let depth: Int
    /// The member it stands under, nil at the top: it reports to the person.
    var parentID: UUID?
    /// Whether it is the member that reports to the person.
    let isCEO: Bool
    /// The label after its name: its level, or "CEO"; nil for a CEO whose name says it.
    let tag: HubDetailsTag?
    /// The raw id of its model: what the app started a hire with, else what the member's own
    /// session says; nil while the app does not know it.
    let modelID: String?
    /// The name of the member it reports to, nil when it reports to the person.
    let supervisorName: String?
    /// What the app reads from its screen; nil when it sits idle at an empty prompt.
    let wait: SessionLinkWait?
    /// Its introduction while it has not received it; nil once it has, or when the team keeps
    /// no record of one.
    let pendingIntroduction: SessionLinkMessage?
    /// Whether it is the CTO: the lead that runs the technical leads.
    var isCTO = false
    /// What the app sees its session doing; nil when the app says nothing of it.
    var activity: HubMemberActivity?
    /// The name the app knows for its model (Codex's own list), nil for none: the hub's own
    /// names serve then.
    var knownModelName: String?
    /// Whether the person paused the team's messages: nobody in it is late then.
    var isTeamPaused = false
    /// Where it stands on the roster, and the one click that changes it (L15).
    var staff = HubStaffLabel(word: HubStaffLabel.onTeamWord, acts: [], failure: nil)

    var id: UUID { member.id }

    /// What it does: its role; for the CTO without one, what the seat does.
    var roleText: String {
        let role = member.member.role
        guard role.isEmpty, isCTO else { return role }
        return String(localized: "trace.hub.details.ctoRole", defaultValue: "Runs the technical leads", bundle: .module)
    }

    /// Refreshes the duration of a reported stop.
    var countsTime: Bool {
        if case .stopped? = activity { return true }
        return false
    }

    /// What it is doing, as the row draws it.
    /// - Parameters:
    ///   - now: The time durations are counted to.
    ///   - format: The clock "Last seen" is said in.
    func state(now: Date = Date(), format: TraceFormat = TraceFormat()) -> HubMemberState {
        var state = HubMemberState(activity: activity, wait: wait, isTeamPaused: isTeamPaused, now: now, format: format)
        // Let go, or on its way out or back: that is where it stands (L15).
        if !staff.isOnTeam {
            state = HubMemberState.staffed(staff.word)
            state.detail = staff.failure
        }
        // A block the app can lift says its cause under the state; its fix is in the row's clicks.
        return state
    }

    /// Provider and model as a person says them, the provider alone while the model is unknown;
    /// for a hire, then the effort the app started it with: "Claude Opus 5.5 · high".
    var model: String {
        HubDetailsModelName.text(provider: member.member.provider, modelID: modelID, effort: effort, known: knownModelName)
    }

    /// Provider and model alone.
    var modelName: String {
        HubDetailsModelName.text(provider: member.member.provider, modelID: modelID, known: knownModelName)
    }

    /// The effort the app started a hire with; nil for a session the person linked.
    var effort: String? {
        member.isHire ? member.launchedEffort : nil
    }

    /// "You" for a member that reports to the person, else its supervisor's name.
    var reportsTo: String {
        supervisorName ?? String(localized: "trace.hub.you", defaultValue: "You", bundle: .module)
    }

    /// The row as one sentence for VoiceOver: name, label, role, model, reporting line, state,
    /// then anything unusual about it.
    var accessibilitySentence: String {
        var parts = [member.member.name]
        if let tag { parts.append(tag.text) }
        if !roleText.isEmpty { parts.append(roleText) }
        parts.append(model)
        parts.append(supervisorName.map {
            String.localizedStringWithFormat(String(localized: "trace.hub.details.reportsToMember", defaultValue: "reports to %@", bundle: .module), $0)
        } ?? String(localized: "trace.hub.details.reportsToYou", defaultValue: "reports to you", bundle: .module))
        let state = state()
        parts.append(state.word)
        if let detail = state.detail { parts.append(detail) }
        if pendingIntroduction != nil {
            parts.append(String(localized: "trace.hub.details.introductionQueued", defaultValue: "introduction not sent yet", bundle: .module))
        }
        return parts.joined(separator: ", ")
    }
}

/// A hire on its way in, as the Details page draws it under the member that hires it: never a
/// member's row, since it is none yet.
struct HubDetailsPendingRow: Identifiable, Equatable {
    let hire: HubPendingHire
    /// One more than its hirer's; 0 when its hirer is no longer in the team.
    let depth: Int
    /// The name of the member that hires it; empty when the team never held that member.
    let hirerName: String

    var id: String { hire.id }

    /// The label of the level it is hired at.
    var tag: HubDetailsTag? {
        HubDetailsTag(rank: hire.rank)
    }

    /// The level it is hired at.
    var rank: SessionLinkRole {
        hire.rank
    }

    /// What it is hired to run: "Codex gpt-6.1-sol · medium".
    var model: String {
        HubDetailsModelName.text(provider: hire.provider, modelID: hire.model, effort: hire.effort, known: knownModelName)
    }

    /// The provider and model it is hired to run, without the effort.
    var modelName: String {
        HubDetailsModelName.text(provider: hire.provider, modelID: hire.model, known: knownModelName)
    }

    /// The name the app knows for the model it is hired to run, nil for none.
    var knownModelName: String?

    /// "Starting", or "Did not start" for a hire whose start failed.
    var stateWord: String {
        switch hire.state {
        case .starting: String(localized: "trace.hub.hire.starting", defaultValue: "Starting", bundle: .module)
        case .failed: String(localized: "trace.hub.hire.failed", defaultValue: "Did not start", bundle: .module)
        }
    }

    /// Why its start failed, nil while it is starting.
    var reason: String? {
        if case let .failed(reason) = hire.state { reason.isEmpty ? nil : reason } else { nil }
    }

    /// Whether its start failed: the row then offers to clear it.
    var hasFailed: Bool {
        if case .failed = hire.state { true } else { false }
    }

    /// The row as one sentence for VoiceOver.
    var accessibilitySentence: String {
        var parts = [hire.name]
        if let tag { parts.append(tag.text) }
        if !hire.role.isEmpty { parts.append(hire.role) }
        parts.append(model)
        if !hirerName.isEmpty {
            parts.append(String.localizedStringWithFormat(String(localized: "trace.hub.hire.hiredBy", defaultValue: "hired by %@", bundle: .module), hirerName))
        }
        parts.append(stateWord)
        if let reason { parts.append(reason) }
        return parts.joined(separator: ", ")
    }
}

/// One line of the Details table: a member, or a hire on its way in.
enum HubDetailsEntry: Identifiable, Equatable {
    case member(HubDetailsRow)
    case pending(HubDetailsPendingRow)

    var id: String {
        switch self {
        case let .member(row): "member-\(row.id.uuidString)"
        case let .pending(row): "pending-\(row.id)"
        }
    }

    /// How far the line is indented.
    var depth: Int {
        switch self {
        case let .member(row): row.depth
        case let .pending(row): row.depth
        }
    }
}

/// What the Details page shows of a team: the members it has now from the top of the hierarchy
/// down, and the hires on their way in, each under the member that hires it.
struct HubDetailsTeam: Equatable {
    /// The members still in the team. One that left is in no row.
    let rows: [HubDetailsRow]
    /// The table's lines in the order it draws them: the members, and each hire on its way in
    /// after the members its hirer already has.
    let entries: [HubDetailsEntry]

    /// The hires on their way in, in the table's order.
    var pending: [HubDetailsPendingRow] {
        entries.compactMap { if case let .pending(row) = $0 { row } else { nil } }
    }

    /// Builds the roster from saved members, hook facts and terminal availability.
    init(
        link: SessionLink, waits: [UUID: SessionLinkWait], activity: (UUID) -> HubMemberActivity? = { _ in nil },
        modelName: (SessionProvider, String) -> String? = { _, _ in nil }, modelID: (SessionLinkMember) -> String?
    ) {
        let tree = HubTeamTree(link: link)
        let names = Dictionary(link.members.map { ($0.panelID, $0.name) }, uniquingKeysWith: { first, _ in first })
        let isTeamPaused = if case .paused = link.state { true } else { false }
        let rows: [HubDetailsRow] = tree.lines.map { line in
            let member = line.member
            // The seats as the team holds them: a seat whose member left is nobody's.
            let isCEO = link.seat(of: member.id) == .ceo
            let isCTO = link.seat(of: member.id) == .cto
            let introduction = link.log.first { $0.to == member.id && $0.kind == .introduction }
            let tag: HubDetailsTag? = if isCEO {
                Self.tag(of: member.member, isCEO: true)
            } else if isCTO {
                HubDetailsTag.seat(.cto, name: member.member.name)
            } else {
                HubDetailsTag(level: line.level)
            }
            // The app starts every hire itself: what it launched is the truth, whatever the
            // session says of itself.
            let model = (member.isHire ? member.launchedModel : nil) ?? modelID(member.member)
            return HubDetailsRow(
                member: member,
                depth: line.depth,
                parentID: line.parent,
                isCEO: isCEO,
                tag: tag,
                modelID: model,
                supervisorName: line.parent.flatMap { names[$0] },
                wait: waits[member.id],
                pendingIntroduction: introduction.flatMap { message in
                    if case .sent = message.state { nil } else { message }
                },
                isCTO: isCTO,
                activity: activity(member.id),
                knownModelName: model.flatMap { modelName(member.member.provider, $0) },
                isTeamPaused: isTeamPaused,
                staff: HubStaffLabel.of(
                    member.id, in: link, wait: waits[member.id]
                )
            )
        }
        self.rows = rows
        var entries = rows.map(HubDetailsEntry.member)
        for hire in HubPendingHire.all(in: link) {
            let name = names[hire.hirer] ?? ""
            let known = modelName(hire.provider, hire.model)
            let row = HubDetailsPendingRow(hire: hire, depth: 0, hirerName: name, knownModelName: known)
            // A technical lead joins under the CTO; a worker joins under its own lead.
            guard row.rank != .ceo, row.rank != .cto,
                  let place = entries.firstIndex(where: { if case let .member(member) = $0 { member.id == (hire.rank == .technicalLead ? link.seatedCTO : hire.hirer) } else { false } }) else {
                entries.append(.pending(row))
                continue
            }
            // After everything already under its hirer: where it will be once it is a member.
            let depth = entries[place].depth + 1
            var end = place + 1
            while end < entries.count, entries[end].depth >= depth { end += 1 }
            entries.insert(.pending(HubDetailsPendingRow(hire: hire, depth: depth, hirerName: name, knownModelName: known)), at: end)
        }
        self.entries = entries
    }

    /// "CEO" for the CEO, else the label of its rank. A CEO whose own name already reads "CEO"
    /// gets none: the label would only say the name twice.
    static func tag(of member: SessionLinkMember, isCEO: Bool) -> HubDetailsTag? {
        isCEO ? HubDetailsTag.seat(.ceo, name: member.name) : HubDetailsTag(rank: member.rank)
    }
}

/// The words under the team's title on the Details page.
enum HubDetailsHeading {
    /// "5 members · started today at 13:31": how many members, and when the team started, said
    /// the way a person would for today, yesterday, this year and before.
    /// - Parameter project: The team's project name, first when it has one: "Lotus · 5 members · ...".
    static func subtitle(project: String? = nil, memberCount: Int, startedAt: Date, now: Date, format: TraceFormat = TraceFormat()) -> String {
        let members = memberCount == 1
            ? String(localized: "trace.hub.details.oneMember", defaultValue: "1 member", bundle: .module)
            : String.localizedStringWithFormat(String(localized: "trace.hub.details.members", defaultValue: "%lld members", bundle: .module), Int64(memberCount))
        return (project.map { $0 + " · " } ?? "") + members + " · " + started(startedAt, now: now, format: format)
    }

    /// "started today at 13:31", "started yesterday at 09:40", "started Oct 3 at 13:31", then
    /// the day alone for an earlier year.
    static func started(_ date: Date, now: Date, format: TraceFormat) -> String {
        let calendar = format.calendar
        let style = Date.FormatStyle(locale: format.locale, calendar: calendar, timeZone: calendar.timeZone)
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: format.locale, calendar: calendar, timeZone: calendar.timeZone))
        if calendar.isDate(date, inSameDayAs: now) {
            return String.localizedStringWithFormat(String(localized: "trace.hub.details.startedToday", defaultValue: "started today at %@", bundle: .module), time)
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return String.localizedStringWithFormat(String(localized: "trace.hub.details.startedYesterday", defaultValue: "started yesterday at %@", bundle: .module), time)
        }
        if calendar.isDate(date, equalTo: now, toGranularity: .year) {
            return String.localizedStringWithFormat(
                String(localized: "trace.hub.details.startedOnDay", defaultValue: "started %1$@ at %2$@", bundle: .module),
                date.formatted(style.month(.abbreviated).day()), time
            )
        }
        return String.localizedStringWithFormat(
            String(localized: "trace.hub.details.startedOnDate", defaultValue: "started %@", bundle: .module),
            date.formatted(style.month(.abbreviated).day().year())
        )
    }
}

