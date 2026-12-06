import CmuxTrace
import Foundation
@testable import CmuxTraceUI

/// Teams for the Details page's tests: the one its mock-up draws, and others that stretch it.
enum HubDetailsFixtures {
    /// A team with what the app knows about each member beside the link itself.
    struct Team {
        var link: SessionLink
        var waits: [UUID: SessionLinkWait] = [:]
        /// The raw model id of each member's session.
        var models: [UUID: String] = [:]

        var details: HubDetailsTeam {
            HubDetailsTeam(link: link, waits: waits) { models[$0.panelID] }
        }
    }

    /// 13:31 on a day in October 2026, UTC: when the mock-up's team started.
    static let start = Date(timeIntervalSince1970: 1_791_207_060)

    /// A clock and words that never depend on the machine: 24-hour English, UTC.
    static var format: TraceFormat {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return TraceFormat(locale: Locale(identifier: "en_GB"), calendar: calendar)
    }

    private static func member(
        _ id: UUID, _ provider: SessionProvider, _ name: String, _ role: String, supervisor: UUID? = nil, rank: SessionLinkRole? = nil
    ) -> SessionLinkMember {
        SessionLinkMember(panelID: id, sessionID: nil, provider: provider, name: name, role: role, supervisor: supervisor, rank: rank)
    }

    /// The mock-up's team: a CEO, two leads, a worker under one of them and one under the CEO.
    static func mockup() -> Team {
        let ids = (0..<5).map { _ in UUID() }
        var link = SessionLink(workspaceID: UUID(), members: [
            member(ids[0], .claude, "CEO", "Plans, assigns, reports to you"),
            member(ids[1], .codex, "Backend", "API and database", rank: .technicalLead),
            member(ids[2], .claude, "Frontend", "Invoices page and download dialog", rank: .technicalLead),
            member(ids[3], .claude, "Tests", "Writes and runs the tests", supervisor: ids[1], rank: .worker),
            member(ids[4], .codex, "Review", "Reviews before merge", rank: .worker),
        ], brief: "Build the billing export: a CSV download from the invoices page, ISO dates, behind the exports flag.", createdAt: start)
        link.setCEO(ids[0])
        return Team(
            link: link,
            waits: [:],
            models: [ids[0]: "claude-opus-5-5", ids[1]: "gpt-6.1-sol", ids[2]: "claude-sonnet-5", ids[3]: "claude-haiku-4-5", ids[4]: "gpt-6-astra"]
        )
    }

    /// Four levels, long names and roles, a manager, and every state a member can be in.
    static func stretched() -> Team {
        let ids = (0..<10).map { _ in UUID() }
        var link = SessionLink(workspaceID: UUID(), members: [
            member(ids[0], .claude, "Alpha", "Plans the quarter, assigns the work, and reports to you every time a decision is needed or a risk appears"),
            member(ids[1], .codex, "Database migration lead", "Owns the schema changes, the backfills and the rollback plan for the billing tables", rank: .technicalLead),
            member(ids[2], .claude, "Quality and release engineering team", "Release checklists", supervisor: ids[1], rank: .technicalLead),
            member(ids[3], .claude, "Tests", "Writes and runs the tests", supervisor: ids[2], rank: .worker),
            member(ids[4], .codex, "Review", "", supervisor: ids[3], rank: .worker),
            member(ids[5], .claude, "Frontend", "Invoices page and download dialog", rank: .technicalLead),
            member(ids[6], .claude, "Docs", "Writes the changelog", supervisor: ids[5]),
            member(ids[7], .codex, "Support", "Answers questions from the other teams", rank: .worker),
            member(ids[8], .claude, "Ops", "Deploys", rank: .worker),
            member(ids[9], .codex, "Night shift", "Watches the queues while the others sleep", rank: .worker),
        ], brief: """
        Build the billing export: a CSV download from the invoices page, ISO dates, behind the exports flag.
        Keep the current invoices API as it is. Every change ships behind the flag, with its migration and a way back. \
        Ask before touching anything outside the billing module.
        """, createdAt: start.addingTimeInterval(-86_400))
        link.setCEO(ids[0])
        return Team(
            link: link,
            waits: [
                ids[0]: .notRunning, ids[2]: .notRunning, ids[3]: .notRunning, ids[4]: .notRunning,
                ids[6]: .notRunning, ids[8]: .asleep, ids[9]: .asleep,
            ],
            models: [ids[0]: "claude-opus-5-5[1m]", ids[1]: "gpt-6.1-sol", ids[2]: "claude-sonnet-5-5-20260815", ids[5]: "claude-fable-5-1", ids[9]: "gpt-6-astra"]
        )
    }

    /// Sessions the person linked themselves: no CEO, no rank, nobody under anybody.
    static func withoutCEO() -> Team {
        let ids = (0..<3).map { _ in UUID() }
        let link = SessionLink(workspaceID: UUID(), members: [
            member(ids[0], .claude, "Author", "Implements the change"),
            member(ids[1], .codex, "Reviewer", "Challenges correctness"),
            member(ids[2], .claude, "Tests", ""),
        ], brief: "", createdAt: start)
        return Team(link: link, waits: [:], models: [ids[0]: "claude-opus-5-5"])
    }

    /// Twelve members: more rows than the page is tall.
    static func twelve() -> Team {
        let ids = (0..<12).map { _ in UUID() }
        let names = ["CEO", "Backend", "Frontend", "Tests", "Review", "Docs", "Design", "Data", "Mobile", "Infra", "Security", "Support"]
        var link = SessionLink(workspaceID: UUID(), members: names.enumerated().map { index, name in
            let supervisor: UUID? = switch index {
            case 3, 7: ids[1]
            case 6, 8: ids[2]
            case 10: ids[9]
            default: nil
            }
            let rank: SessionLinkRole? = index == 0 ? nil : ([1, 2, 9].contains(index) ? .technicalLead : .worker)
            return member(ids[index], index.isMultiple(of: 2) ? .claude : .codex, name, "Owns \(name.lowercased())", supervisor: supervisor, rank: rank)
        }, brief: "Build the billing export: a CSV download from the invoices page, ISO dates, behind the exports flag.", createdAt: start)
        link.setCEO(ids[0])
        return Team(
            link: link,
            waits: Dictionary(uniqueKeysWithValues: ids.enumerated().filter { $0.offset % 3 == 0 }.map { ($0.element, SessionLinkWait.asleep) }),
            models: Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($0.element, $0.offset.isMultiple(of: 2) ? "claude-opus-5-5" : "gpt-6.1-sol") })
        )
    }

    /// The mock-up's team with a brief of several paragraphs, as a person who plans in writing
    /// would give it.
    static func longBrief() -> Team {
        var team = mockup()
        team.link.brief = """
        Build the billing export: a CSV download from the invoices page, ISO dates, behind the exports flag.
        Keep the current invoices API as it is. Every change ships behind the flag, with its migration and a way back.
        Backend owns the export endpoint and the query; it reads from the replica and never locks the invoices table.
        Frontend owns the download dialog: a date range, a currency filter, and a progress line for large exports.
        Tests cover the endpoint, the dialog and one export of ten thousand invoices from end to end.
        Review reads every change before it merges and says no to anything outside the billing module.
        Ask before touching anything else. Report once a day, and at once when something blocks the team.
        """
        return team
    }

    /// The mock-up's team right after it started: introductions on their way, at every stage.
    static func introducing() -> Team {
        var team = mockup()
        var next = 0
        team.link.introduce(now: start, makeID: { next += 1; return String(format: "%012x", next) }) { member, _ in "Introduction for \(member.name)" }
        let ids = team.link.members.map(\.panelID)
        let references = team.link.log.map(\.id)
        // The CEO has it; Backend's was submitted; Frontend's waits on the person; Tests' is
        // typed and not submitted; Review's still waits.
        team.link.markSent(references[0], at: start)
        team.link.markSent(references[1], at: start)
        team.link.markAttempted(references[3], at: start)
        team.waits = [ids[2]: .notRunning, ids[3]: .notRunning]
        return team
    }
}
