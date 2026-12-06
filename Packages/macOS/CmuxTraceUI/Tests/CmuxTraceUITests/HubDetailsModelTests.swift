import AppKit
import CmuxTrace
import Foundation
import Testing
@testable import CmuxTraceUI

/// What the Details page shows of a team, as plain values: its rows, its words, its columns.
@Suite("Hub details")
struct HubDetailsModelTests {
    private let start = HubDetailsFixtures.start

    private func team(_ members: [SessionLinkMember], ceo: UUID? = nil) -> SessionLink {
        var link = SessionLink(workspaceID: UUID(), members: members, brief: "", createdAt: start)
        link.setCEO(ceo)
        return link
    }

    private func member(_ name: String, id: UUID = UUID(), supervisor: UUID? = nil, rank: SessionLinkRole? = nil) -> SessionLinkMember {
        SessionLinkMember(panelID: id, sessionID: nil, provider: .claude, name: name, role: "", supervisor: supervisor, rank: rank)
    }

    private func rows(_ link: SessionLink, waits: [UUID: SessionLinkWait] = [:]) -> [HubDetailsRow] {
        HubDetailsTeam(link: link, waits: waits) { _ in nil }.rows
    }

    // MARK: Rows

    @Test func theCEOIsLabelledUnlessItsNameAlreadySaysIt() {
        let alpha = UUID()
        #expect(rows(team([member("Alpha", id: alpha, rank: .technicalLead), member("Bravo")], ceo: alpha)).map(\.tag) == [.ceo, .worker])
        for name in ["CEO", "ceo", " Ceo "] {
            let id = UUID()
            #expect(rows(team([member(name, id: id), member("Bravo")], ceo: id)).first?.tag == nil)
        }
        // A member merely called "CEO" is not the CEO.
        let named = rows(team([member("CEO", rank: .technicalLead), member("Alpha", id: alpha)], ceo: alpha))
        #expect(named.map(\.member.member.name) == ["Alpha", "CEO"])
        #expect(named.map(\.tag) == [.ceo, .technicalLead])
        #expect(named.map(\.isCEO) == [true, false])
    }

    // MARK: VoiceOver

    @Test func aRowReadsAsOneSentence() {
        let rows = HubDetailsFixtures.mockup().details.rows
        #expect(rows.map(\.accessibilitySentence) == [
            "CEO, Plans, assigns, reports to you, Claude Opus 5.5, reports to you, Unknown",
            "Backend, Technical lead, API and database, Codex GPT-6.1 Sol, reports to you, Unknown",
            "Tests, Worker, Writes and runs the tests, Claude Haiku 4.5, reports to Backend, Unknown",
            "Frontend, Technical lead, Invoices page and download dialog, Claude Sonnet 5, reports to you, Unknown",
            "Review, Worker, Reviews before merge, Codex GPT-6 Astra, reports to you, Unknown",
        ])
    }

    @Test func theSentenceSaysWhatIsUnusualAboutAMember() {
        let stretched = HubDetailsFixtures.stretched().details.rows
        // No role, no known model, a state that needs the person; the line the team keeps for it.
        #expect(stretched.first { $0.member.member.name == "Review" }?.accessibilitySentence == "Review, Worker, Codex, reports to you, Not running")
        // Messages held by the person.
        #expect(stretched.first { $0.member.member.name == "Support" }?.accessibilitySentence
            == "Support, Worker, Answers questions from the other teams, Codex, reports to you, Unknown")
        #expect(stretched.first?.accessibilitySentence.hasPrefix("Alpha, CEO, Plans the quarter") == true)

        let introducing = HubDetailsFixtures.introducing().details.rows
        #expect(introducing.first { $0.member.member.name == "Review" }?.accessibilitySentence
            == "Review, Worker, Reviews before merge, Codex GPT-6 Astra, reports to you, Unknown, introduction not sent yet")
    }

    // MARK: Heading

    @Test func theSubtitleCountsTheMembersAndSaysWhenTheTeamStarted() {
        let format = HubDetailsFixtures.format
        func subtitle(_ count: Int, now: TimeInterval) -> String {
            HubDetailsHeading.subtitle(memberCount: count, startedAt: start, now: start.addingTimeInterval(now), format: format)
        }
        #expect(subtitle(5, now: 3_600) == "5 members · started today at 13:31")
        #expect(subtitle(1, now: 60) == "1 member · started today at 13:31")
        #expect(subtitle(12, now: 86_400) == "12 members · started yesterday at 13:31")
        #expect(subtitle(2, now: 5 * 86_400) == "2 members · started 5 Oct at 13:31")
        #expect(subtitle(2, now: 400 * 86_400) == "2 members · started 5 Oct 2026")
    }

    // MARK: Brief

    /// On the main actor, as the card that counts its brief's lines is.
    @MainActor
    @Test func aBriefIsCountedInLinesAtTheWidthItHas() {
        let brief = HubDetailsFixtures.mockup().link.brief
        // The mock-up's brief holds on one line of its card, and takes more in a narrow one.
        #expect(HubDetailsBriefCard.lineCount(of: brief, width: 784) == 1)
        #expect(HubDetailsBriefCard.lineCount(of: brief, width: 300) == 3)
        #expect(HubDetailsBriefCard.lineCount(of: "", width: 784) == 0)
        #expect(HubDetailsBriefCard.lineCount(of: "one\ntwo\nthree\nfour\nfive", width: 784) == 5)
        // Larger text takes more lines.
        #expect(HubDetailsBriefCard.lineCount(of: brief, width: 784, scale: 2) == 2)
        // Only a brief longer than the fold is folded.
        #expect(HubDetailsBriefCard.lineCount(of: HubDetailsFixtures.stretched().link.brief, width: 784) <= HubDetailsBriefCard.foldedLines)
        #expect(HubDetailsBriefCard.lineCount(of: HubDetailsFixtures.longBrief().link.brief, width: 784) > HubDetailsBriefCard.foldedLines)
    }

    // MARK: Model names

    @Test(arguments: [
        (SessionProvider.claude, "claude-opus-5-5", "Claude Opus 5.5"),
        (.claude, "claude-haiku-4-5", "Claude Haiku 4.5"),
        (.claude, "claude-sonnet-5", "Claude Sonnet 5"),
        (.codex, "gpt-6.1-sol", "Codex GPT-6.1 Sol"),
        (.codex, "gpt-6-astra", "Codex GPT-6 Astra"),
        // A Codex model without a known name keeps its id.
        (.codex, "gpt-7-nova", "Codex gpt-7-nova"),
        // A release date, a "latest" mark and a larger window do not change the name.
        (.claude, "claude-haiku-4-5-20251001", "Claude Haiku 4.5"),
        (.claude, "claude-sonnet-4-5-2025-09-29", "Claude Sonnet 4.5"),
        (.claude, "claude-opus-5-5[1m]", "Claude Opus 5.5"),
        (.claude, "claude-3-7-sonnet-latest", "Claude Sonnet 3.7"),
        // A model the app's pickers do not list yet.
        (.claude, "claude-mythos-6", "Claude Mythos 6"),
        // An id of another form is shown as it is, without the provider's name twice.
        (.claude, "claude-x9", "claude-x9"),
        (.claude, "bedrock/opus", "Claude bedrock/opus"),
        (.codex, "codex-mini-latest", "codex-mini-latest"),
    ])
    func aModelIsNamedAsAPersonSaysIt(provider: SessionProvider, modelID: String, name: String) {
        #expect(HubDetailsModelName.text(provider: provider, modelID: modelID) == name)
    }

    @Test func anUnknownModelIsTheProvidersNameAlone() {
        #expect(HubDetailsModelName.text(provider: .claude, modelID: nil) == "Claude")
        #expect(HubDetailsModelName.text(provider: .codex, modelID: "") == "Codex")
    }

    // MARK: Columns

    /// The room the mock-up's team needs, measured as the page does.
    private var mockupNeeds: HubDetailsNeeds {
        var needs = HubDetailsNeeds(rows: HubDetailsFixtures.mockup().details.rows, titles: (model: "Model", reportsTo: "Reports to", action: "Open terminal"))
        // Keep column allocation independent of the wider technical-lead label.
        needs.member = 182
        return needs
    }

    /// The room a row takes: its columns, the spaces between them and its two insets.
    private func rowWidth(_ columns: HubDetailsColumns) -> CGFloat {
        let widths = [columns.member, columns.role, columns.model, columns.reportsTo, columns.state, columns.action].compactMap { $0 }
        return widths.reduce(0, +) + CGFloat(widths.count - 1) * HubDetailsMetrics.columnSpacing + 2 * HubDetailsMetrics.rowInset
    }

    @Test func onItsArtboardTheTableShowsEveryColumnAndTheRoleIsNotSqueezed() {
        // 880 points less the page's margins.
        let columns = HubDetailsColumns(width: 816, needs: mockupNeeds)
        #expect(columns.reportsTo != nil)
        #expect(columns.model != nil)
        #expect(rowWidth(columns) == 816)
        // The mock-up left the role 78 points; here it holds "Plans, assigns, reports to you" on
        // its two lines, beside the models' names.
        #expect((columns.role ?? 0) >= 175)
        // The others are as wide as their words, never wider than the mock-up drew them.
        #expect(columns.member == 183)
        #expect(columns.member <= HubDetailsColumns.comfortable.member)
        #expect(columns.state == HubDetailsColumns.narrowest.state)
    }

    @Test func aWideTableTakesTheMockupsWidthsAndTheRoleTheRest() {
        let columns = HubDetailsColumns(width: 1_136, needs: mockupNeeds)
        #expect(columns.member == 232)
        #expect(columns.model == 150)
        #expect(columns.reportsTo == 76)
        #expect(columns.action == 92)
        #expect(columns.state == 100)
        // What is left of 1136 once the two insets, five spaces and the other columns are taken.
        #expect(columns.role == CGFloat(382))
    }

    @Test func aNarrowTableDropsReportsToThenWritesTheRoleUnderTheNameThenDropsTheModel() {
        let needs = mockupNeeds
        let fiveColumns = HubDetailsColumns(width: 720, needs: needs)
        #expect(fiveColumns.reportsTo == nil)
        #expect((fiveColumns.role ?? 0) >= HubDetailsColumns.roleRange.lowerBound)
        #expect(fiveColumns.model != nil)

        let stacked = HubDetailsColumns(width: 580, needs: needs)
        #expect(stacked.isStacked)
        #expect(stacked.reportsTo == nil)
        #expect(stacked.model != nil)
        #expect(stacked.member >= HubDetailsColumns.narrowestStackedMember)

        let narrowest = HubDetailsColumns(width: 440, needs: needs)
        #expect(narrowest.isStacked)
        #expect(narrowest.model == nil)
        #expect(narrowest.member > 200)
    }

    @Test func theColumnsFillTheTableExactlyAtEveryWidth() {
        let teams = [HubDetailsFixtures.mockup(), HubDetailsFixtures.stretched(), HubDetailsFixtures.withoutCEO(), HubDetailsFixtures.twelve()]
        for team in teams {
            let needs = HubDetailsNeeds(rows: team.details.rows, titles: (model: "Model", reportsTo: "Reports to", action: "Open terminal"))
            for width in stride(from: CGFloat(360), through: 1_700, by: 7) {
                let columns = HubDetailsColumns(width: width, needs: needs)
                #expect(rowWidth(columns) == width, "width \(width)")
                #expect(columns.member > 0)
                // The role keeps the least it is worth showing; beside a state longer than the
                // everyday ones it keeps half of it.
                let hasALongState = (needs.state + 1).rounded(.up) > HubDetailsColumns.narrowest.state
                if let role = columns.role {
                    #expect(role >= (hasALongState ? HubDetailsColumns.narrowestRole : HubDetailsColumns.roleRange.lowerBound), "width \(width)")
                }
                // The action's words are never cut, and keep the room that holds the "…" menu
                // clear of the state beside it.
                #expect(columns.action >= needs.action + HubDetailsMetrics.moreClearance)
            }
        }
    }

    // MARK: The state's column

    private let titles = (model: "Model", reportsTo: "Reports to", action: "Open terminal")

    /// The states longer than the everyday ones: each asks for more than the column's narrowest.
    private let longStates: [SessionLinkWait] = [.notRunning, .asleep]

    /// The width of the longest state a row once said (a 19-letter phrase with its mark, 143 to
    /// 145 pt): the column's sums are the same whatever says it, a long reason for one.
    private var longStateWidth: CGFloat {
        HubDetailsMetrics.stateMarkSize + HubDetailsMetrics.stateMarkSpacing
            + ("Cannot check prompt" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width
    }

    /// The mock-up's team with one state that long.
    private var mockupNeedsWithALongState: HubDetailsNeeds {
        var needs = mockupNeeds
        needs.state = longStateWidth
        return needs
    }

    /// The mock-up's team with its last member in some state.
    private func mockupNeeds(with wait: SessionLinkWait) -> HubDetailsNeeds {
        var team = HubDetailsFixtures.mockup()
        team.waits[team.link.members[4].panelID] = wait
        var needs = HubDetailsNeeds(rows: team.details.rows, titles: titles)
        needs.member = mockupNeeds.member
        return needs
    }

    /// The stretched team: long names, and every state a member can be in.
    private var stretchedNeeds: HubDetailsNeeds {
        var needs = HubDetailsNeeds(rows: HubDetailsFixtures.stretched().details.rows, titles: titles)
        needs.state = max(needs.state, longStateWidth)
        return needs
    }

    /// The stretched team with every member idle.
    private var idleStretchedNeeds: HubDetailsNeeds {
        HubDetailsNeeds(rows: HubDetailsFixtures.stretched().details.rows.map { row in
            HubDetailsRow(member: row.member, depth: row.depth, isCEO: row.isCEO, tag: row.tag, modelID: row.modelID, supervisorName: row.supervisorName, wait: nil, pendingIntroduction: nil)
        }, titles: titles)
    }

    @Test func aStateNeverWrapsWhereverThereIsARoleColumn() {
        // Each longer state on the mock-up's team, and the stretched team with all of them: on
        // every page that shows a role column, the state's column holds the longest on one line.
        for needs in longStates.map({ mockupNeeds(with: $0) }) + [stretchedNeeds] {
            var wrapped: [CGFloat] = []
            var squeezed: [CGFloat] = []
            var pagesWithARoleColumn = 0
            for pageWidth in stride(from: CGFloat(400), through: 1_400, by: 1) {
                let columns = HubDetailsColumns.layout(pageWidth: pageWidth, needs: needs).columns
                guard let role = columns.role else { continue }
                pagesWithARoleColumn += 1
                if columns.state < needs.state { wrapped.append(pageWidth) }
                if role < HubDetailsColumns.narrowestRole { squeezed.append(pageWidth) }
            }
            #expect(pagesWithARoleColumn > 400)
            #expect(wrapped.isEmpty, "the state wraps on \(wrapped.count) pages, from \(wrapped.first ?? 0) to \(wrapped.last ?? 0)")
            #expect(squeezed.isEmpty, "the role is squeezed on \(squeezed.count) pages, from \(squeezed.first ?? 0) to \(squeezed.last ?? 0)")
        }
    }

    @Test func theRoleGivesTheStateItsRoomEvenAtItsLeast() {
        // The artboard, and one member of the mock-up's team whose prompt cannot be checked: the
        // role gives the 59 points the state lacks, and no other column moves or leaves.
        let needs = mockupNeedsWithALongState
        let before = HubDetailsColumns(width: 816, needs: mockupNeeds)
        let columns = HubDetailsColumns(width: 816, needs: needs)
        #expect(columns.state >= needs.state)
        #expect(columns.state - before.state == (before.role ?? 0) - (columns.role ?? 0))
        #expect((columns.role ?? 0) < HubDetailsColumns.roleRange.lowerBound)
        #expect(columns.member == before.member)
        #expect(columns.model == before.model)
        #expect(columns.reportsTo == before.reportsTo)
        #expect(columns.action == before.action)
        #expect(rowWidth(columns) == 816)
    }

    @Test func theRoleKeepsHalfOfTheLeastItIsWorthShowing() {
        // A state longer than any the app has, as another language's words could be: the role
        // stops giving at half of its least, and the state takes what that leaves.
        var needs = mockupNeeds
        needs.state = 400
        let before = HubDetailsColumns(width: 720, needs: mockupNeeds)
        let columns = HubDetailsColumns(width: 720, needs: needs)
        #expect(HubDetailsColumns.narrowestRole == HubDetailsColumns.roleRange.lowerBound / 2)
        #expect(before.reportsTo == nil)
        #expect(columns.role == HubDetailsColumns.narrowestRole)
        #expect(columns.state == before.state + (before.role ?? 0) - HubDetailsColumns.narrowestRole)
        #expect(rowWidth(columns) == 720)
        // The same on the narrowest table that shows every column, where the role is at its least.
        let everyColumn = HubDetailsColumns(width: 779, needs: needs)
        #expect(HubDetailsColumns(width: 779, needs: mockupNeeds).role == HubDetailsColumns.roleRange.lowerBound)
        #expect(everyColumn.reportsTo != nil)
        #expect(everyColumn.role == HubDetailsColumns.narrowestRole)
        #expect(rowWidth(everyColumn) == 779)
        // With all the room it wants, the state stops at its widest.
        #expect(HubDetailsColumns(width: 1_136, needs: needs).state == HubDetailsColumns.widest.state)
    }

    @Test func theTablesShapeNeverFollowsTheStates() {
        for troubled in longStates.map({ mockupNeeds(with: $0) }) {
            for pageWidth in stride(from: CGFloat(400), through: 1_300, by: 1) {
                let one = HubDetailsColumns.layout(pageWidth: pageWidth, needs: mockupNeeds)
                let other = HubDetailsColumns.layout(pageWidth: pageWidth, needs: troubled)
                // The same columns show, inside the same margins, whatever the members are
                // doing; only widths move.
                #expect((one.columns.role == nil) == (other.columns.role == nil), "page \(pageWidth)")
                #expect((one.columns.model == nil) == (other.columns.model == nil), "page \(pageWidth)")
                #expect((one.columns.reportsTo == nil) == (other.columns.reportsTo == nil), "page \(pageWidth)")
                #expect(one.margin == other.margin, "page \(pageWidth)")
                #expect(other.columns.state >= one.columns.state)
                #expect(rowWidth(other.columns) == pageWidth - 2 * other.margin)
            }
        }
    }

    @Test func whereTheRoleIsUnderTheNameTheMembersCellGivesWhatItHasBeyondItsNames() {
        let needs = mockupNeedsWithALongState
        // A page of 620 points: its margins are 20 there. The names need 184 points of the
        // member's cell; what the cell has beyond the least it takes is the role's, and goes
        // to the state.
        let layout = HubDetailsColumns.layout(pageWidth: 620, needs: needs)
        #expect(layout.columns.isStacked)
        #expect(layout.columns.member == HubDetailsColumns.narrowestStackedMember)
        #expect(layout.columns.state == HubDetailsColumns.narrowest.state + 15)
        #expect(layout.columns.state < needs.state)
        #expect(rowWidth(layout.columns) == 620 - 2 * layout.margin)
        // With more room the same shape holds every state on one line.
        let wider = HubDetailsColumns.layout(pageWidth: 700, needs: needs)
        #expect(wider.columns.isStacked)
        #expect(wider.columns.state >= needs.state)
        // So does a narrower page, once the model has left and its room is the cell's.
        let narrower = HubDetailsColumns.layout(pageWidth: 560, needs: needs)
        #expect(narrower.columns.model == nil)
        #expect(narrower.columns.state >= needs.state)
        #expect(narrower.columns.member >= HubDetailsColumns.narrowestStackedMember)
        #expect(rowWidth(narrower.columns) == 560 - 2 * narrower.margin)
    }

    @Test func aNameTheMockupsWidthHoldsIsNeverCutToWidenTheState() {
        // The stretched team at 620 points: the member's cell is under the mock-up's 232
        // already, so it gives nothing and the state keeps its narrowest width.
        let needs = stretchedNeeds
        let layout = HubDetailsColumns.layout(pageWidth: 620, needs: needs)
        #expect(layout.columns.isStacked)
        #expect(layout.columns.member < HubDetailsColumns.comfortable.member)
        #expect(layout.columns.state == HubDetailsColumns.narrowest.state)
        #expect(layout.columns.member == HubDetailsColumns.layout(pageWidth: 620, needs: idleStretchedNeeds).columns.member)
        // On every page the cell keeps what it had, or its names up to the mock-up's width.
        for (idle, troubled) in [(mockupNeeds, mockupNeedsWithALongState), (idleStretchedNeeds, needs)] {
            let names = min(max(HubDetailsColumns.narrowestStackedMember, (troubled.member + 1).rounded(.up)), HubDetailsColumns.comfortable.member)
            for pageWidth in stride(from: CGFloat(400), through: 900, by: 1) {
                let before = HubDetailsColumns.layout(pageWidth: pageWidth, needs: idle).columns
                let columns = HubDetailsColumns.layout(pageWidth: pageWidth, needs: troubled).columns
                guard columns.isStacked else { continue }
                #expect(columns.member >= min(before.member, names), "page \(pageWidth)")
            }
        }
    }

    @Test func aNameLongerThanTheMockupsWidthGivesItsRoomToTheState() {
        // The stretched team at 760 points: its longest name needs 377 points and the cell has
        // 359. The cell keeps more than the mock-up's 232, and every state holds on one line.
        let needs = stretchedNeeds
        let before = HubDetailsColumns.layout(pageWidth: 760, needs: idleStretchedNeeds).columns
        let columns = HubDetailsColumns.layout(pageWidth: 760, needs: needs).columns
        #expect(columns.isStacked)
        #expect(before.member < needs.member)
        #expect(columns.state >= needs.state)
        #expect(columns.member >= HubDetailsColumns.comfortable.member)
        #expect(columns.member == before.member - (columns.state - before.state))
    }

    @Test func wordsStillCutComeBeforeAir() {
        let needs = HubDetailsNeeds(rows: HubDetailsFixtures.stretched().details.rows, titles: (model: "Model", reportsTo: "Reports to", action: "Open terminal"))
        // On its artboard the long names are cut at the mock-up's width.
        #expect(HubDetailsColumns(width: 816, needs: needs).member == 232)
        // With room to spare the member's column grows past it for them, up to its limit.
        let wide = HubDetailsColumns(width: 1_500, needs: needs)
        #expect(wide.member == HubDetailsColumns.widest.member)
        #expect((wide.reportsTo ?? 0) > HubDetailsColumns.comfortable.reportsTo)
        // The state holds the longest word on the page, past the width it takes for air alone.
        #expect(wide.state >= needs.state)
        #expect(HubDetailsColumns(width: 1_500, needs: mockupNeeds).state == HubDetailsColumns.comfortable.state)
    }

    @Test func thePageNeverFlipsBetweenItsShapesAsItNarrows() {
        let needs = mockupNeeds
        var wasStacked = false
        var stackedFrom: CGFloat?
        for pageWidth in stride(from: CGFloat(1_300), through: 400, by: -1) {
            let layout = HubDetailsColumns.layout(pageWidth: pageWidth, needs: needs)
            if layout.columns.isStacked {
                if stackedFrom == nil { stackedFrom = pageWidth }
                #expect(layout.margin == HubDetailsMetrics.narrowMargin)
                wasStacked = true
            } else {
                // Once the role is under the name it stays there on every narrower page.
                #expect(!wasStacked, "page \(pageWidth)")
                // The mock-up's margins, wider only once the content has reached its limit.
                let centered = (pageWidth - HubDetailsMetrics.maximumContentWidth) / 2
                #expect(layout.margin == max(HubDetailsMetrics.margin, centered))
            }
            #expect(rowWidth(layout.columns) == pageWidth - 2 * layout.margin)
        }
        // The artboard and the narrow terminal area of the brief fall on either side.
        #expect((620..<880).contains(stackedFrom ?? 0))
    }

    @Test func aVeryWidePageKeepsItsContentAtAReadableWidthCentered() {
        let layout = HubDetailsColumns.layout(pageWidth: 1_800, needs: mockupNeeds)
        #expect(layout.margin == (1_800 - HubDetailsMetrics.maximumContentWidth) / 2)
        #expect(rowWidth(layout.columns) == HubDetailsMetrics.maximumContentWidth)
        // Up to that width the page keeps the mock-up's margins.
        #expect(HubDetailsColumns.layout(pageWidth: 1_200, needs: mockupNeeds).margin == HubDetailsMetrics.margin)
    }

    @Test func largerTextTakesTheRoomOfANarrowerPage() {
        let titles = (model: "Model", reportsTo: "Reports to", action: "Open terminal")
        let rows = HubDetailsFixtures.mockup().details.rows
        // At twice the size the words need about twice the room: a page that held six columns
        // writes the role under the name, as a page half as wide would.
        let doubled = HubDetailsColumns.layout(pageWidth: 1_200, needs: HubDetailsNeeds(rows: rows, titles: titles, scale: 2), growth: 2)
        #expect(doubled.columns.isStacked)
        #expect(doubled.columns.state == 2 * HubDetailsColumns.narrowest.state)
        #expect(rowWidth(doubled.columns) == 1_200 - 2 * doubled.margin)
        // Smaller text keeps the mock-up's own widths.
        #expect(HubDetailsMetrics.growth(percent: 50) == 1)
        #expect(HubDetailsMetrics.growth(percent: 150) == 1.5)
        let smaller = HubDetailsColumns(width: 1_136, needs: HubDetailsNeeds(rows: rows, titles: titles, scale: 0.5), growth: HubDetailsMetrics.growth(percent: 50))
        #expect(smaller.member == HubDetailsColumns.comfortable.member)
    }

    @Test func aMemberFarDownItsLineIsDrawnNoDeeperThanTheLastLevel() {
        #expect(HubDetailsMetrics.indent(atDepth: 0) == 0)
        // The mock-up's two levels: the disc starts 38 then 66 points into the cell.
        #expect(HubDetailsMetrics.indent(atDepth: 1) == 38)
        #expect(HubDetailsMetrics.indent(atDepth: 2) == 66)
        #expect(HubDetailsMetrics.indent(atDepth: 9) == HubDetailsMetrics.indent(atDepth: HubDetailsMetrics.maximumDrawnDepth))
    }
}
