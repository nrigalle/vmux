internal import AppKit
import CoreGraphics

/// The room a team's own words need in each column, in points, each on one line.
struct HubDetailsNeeds: Equatable {
    /// The widest member cell: connector, disc, name and label.
    var member: CGFloat
    /// The longest role.
    var role: CGFloat
    /// The longest model, or the column's title.
    var model: CGFloat
    /// The longest supervisor's name, or the column's title.
    var reportsTo: CGFloat
    /// The longest state among the members' present ones: its mark and its word.
    var state: CGFloat
    /// The row's action.
    var action: CGFloat
}

extension HubDetailsNeeds {
    /// Measures a team's words with the fonts the table draws them in.
    /// - Parameters:
    ///   - rows: The team's rows.
    ///   - pending: The hires on their way in, whose rows share the table's columns.
    ///   - titles: The titles of the Model and Reports to columns, and of the row's action.
    ///   - scale: The app's font magnification, 1 for none.
    init(rows: [HubDetailsRow], pending: [HubDetailsPendingRow] = [], titles: (model: String, reportsTo: String, action: String), scale: CGFloat = 1) {
        func width(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular) -> CGFloat {
            (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size * scale, weight: weight)]).width
        }
        member = 0
        role = 0
        model = width(titles.model, size: 11, weight: .semibold)
        reportsTo = width(titles.reportsTo, size: 11, weight: .semibold)
        state = 0
        action = width(titles.action, size: 12)
        for row in rows {
            var cell = HubDetailsMetrics.indent(atDepth: row.depth) + HubDetailsMetrics.avatarSize
                + HubDetailsMetrics.memberSpacing + width(row.member.member.name, size: 13, weight: .bold)
            if let tag = row.tag {
                cell += HubDetailsMetrics.memberSpacing + width(tag.text, size: 10, weight: .semibold) + 2 * HubDetailsTagMetrics.horizontalPadding
            }
            member = max(member, cell)
            role = max(role, width(row.roleText, size: 13))
            model = max(model, width(row.model, size: 13))
            reportsTo = max(reportsTo, width(row.reportsTo, size: 13))
            // The word on one line, and the line under it (why it waits, what blocks it) too
            // where the role can give the room.
            let live = row.state()
            state = max(state, HubDetailsMetrics.stateMarkSize + HubDetailsMetrics.stateMarkSpacing + max(width(live.word, size: 13), width(live.detail ?? "", size: 12)))
        }
        for row in pending {
            var cell = HubDetailsMetrics.indent(atDepth: row.depth) + HubDetailsMetrics.avatarSize
                + HubDetailsMetrics.memberSpacing + width(row.hire.name, size: 13, weight: .bold)
            if let tag = row.tag {
                cell += HubDetailsMetrics.memberSpacing + width(tag.text, size: 10, weight: .semibold) + 2 * HubDetailsTagMetrics.horizontalPadding
            }
            member = max(member, cell)
            role = max(role, width(row.reason ?? row.hire.role, size: 13))
            model = max(model, width(row.model, size: 13))
            reportsTo = max(reportsTo, width(row.hirerName, size: 13))
            state = max(state, HubDetailsMetrics.stateMarkSize + HubDetailsMetrics.stateMarkSpacing + width(row.stateWord, size: 13))
        }
    }
}

/// Which columns the table shows and how wide each is, for the room it has.
///
/// The role is the one column that stretches. The others take what their words need, between a
/// floor and the width the mock-up gives them. Once the role has room for its longest text, what
/// is left goes first to words still cut in another column, then to the mock-up's widths, then
/// to the role again. A table too narrow for the role drops "Reports to" (the indentation
/// already says it); narrower still, the role moves under the name, and last the model leaves.
///
/// The state is the exception: a state never wraps while there is room to take. Its column
/// holds the longest state on the page on one line, and the role gives that room: wherever it
/// has a column it gives all the state lacks, down to half of the least it is worth showing,
/// where its two lines still hold a short role. Under the name, the role gives what the
/// member's cell has beyond its names, which keep the mock-up's width at most. Which columns
/// show never depends on the states: a state can come and go within a second (a key on its way
/// to a prompt), and it moves widths only.
struct HubDetailsColumns: Equatable {
    /// The member's cell: connector, disc, name and label, and the role too when it is stacked.
    var member: CGFloat
    /// Nil when the role is written under the member's name.
    var role: CGFloat?
    /// Nil when the table is too narrow for it.
    var model: CGFloat?
    /// Nil when the table is too narrow for it.
    var reportsTo: CGFloat?
    /// The state's mark and word.
    var state: CGFloat
    /// The row's action, its words at the trailing edge.
    var action: CGFloat

    /// The narrowest each column gets, whatever its words. The state's holds every everyday
    /// state on one line ("Not running" is the longest), so the table does not move each time a
    /// member starts or stops needing the person; only the rare longer states widen it.
    static let narrowest = (member: CGFloat(160), model: CGFloat(100), reportsTo: CGFloat(58), state: CGFloat(86), action: CGFloat(64))
    /// The widths of the mock-up, which a table with room to spare takes. The state's is wider
    /// than the mock-up's 84, for air around its word.
    static let comfortable = (member: CGFloat(232), model: CGFloat(150), reportsTo: CGFloat(76), state: CGFloat(100), action: CGFloat(92))
    /// The widest a column gets for long words.
    static let widest = (member: CGFloat(360), model: CGFloat(220), reportsTo: CGFloat(160), state: CGFloat(180))
    /// The least a role column is worth showing, and the most it asks for before the others grow.
    static let roleRange: ClosedRange<CGFloat> = 140...280
    /// The least the role keeps beside a state longer than the everyday ones: half of the least
    /// it is worth showing, where it still holds a short role on its two lines.
    static let narrowestRole: CGFloat = 70
    /// The least a member cell with the role under the name needs before the model leaves.
    static let narrowestStackedMember: CGFloat = 200

    /// Whether the role is written under the member's name.
    var isStacked: Bool { role == nil }

    /// - Parameters:
    ///   - width: The table's width, from the left edge of its rows to their right edge.
    ///   - needs: The room the team's words need, measured at the same magnification.
    ///   - growth: How much larger than the mock-up's the text is (see
    ///     ``HubDetailsMetrics/growth(percent:)``): every width below is the mock-up's times it.
    ///   - keepsRoleColumn: False to write the role under the name whatever the width.
    init(width: CGFloat, needs: HubDetailsNeeds, growth: CGFloat = 1, keepsRoleColumn: Bool = true) {
        let spacing = HubDetailsMetrics.columnSpacing
        let inner = max(0, width - 2 * HubDetailsMetrics.rowInset)
        func scaled(_ width: CGFloat) -> CGFloat { (width * growth).rounded() }
        let comfortable = (
            member: scaled(Self.comfortable.member), model: scaled(Self.comfortable.model),
            reportsTo: scaled(Self.comfortable.reportsTo), state: scaled(Self.comfortable.state), action: scaled(Self.comfortable.action)
        )
        let leastRole = scaled(Self.roleRange.lowerBound)
        let narrowestRole = scaled(Self.narrowestRole)
        member = min(max(Self.room(for: needs.member), scaled(Self.narrowest.member)), comfortable.member)
        let model = min(max(Self.room(for: needs.model), scaled(Self.narrowest.model)), comfortable.model)
        let reportsTo = min(max(Self.room(for: needs.reportsTo), scaled(Self.narrowest.reportsTo)), comfortable.reportsTo)
        state = scaled(Self.narrowest.state)
        // The action's words are never cut: the column is as wide as they are, and keeps the
        // room that holds the "…" menu clear of the state.
        action = max(Self.room(for: needs.action) + HubDetailsMetrics.moreClearance, scaled(Self.narrowest.action))
        // What the state lacks to hold the longest one on the page on one line. The columns
        // shown are chosen first, with the state at its narrowest, then it takes this room
        // from the role.
        let stateLack = max(0, min(Self.room(for: needs.state), scaled(Self.widest.state)) - state)

        let withEveryColumn = inner - 5 * spacing - (member + model + reportsTo + state + action)
        let withoutReportsTo = inner - 4 * spacing - (member + model + state + action)
        if keepsRoleColumn, withEveryColumn >= leastRole {
            self.model = model
            self.reportsTo = reportsTo
            state += min(stateLack, withEveryColumn - narrowestRole)
            let roleLeft = inner - 5 * spacing - (member + model + reportsTo + state + action)
            var spare = roleLeft - min(max(Self.room(for: needs.role), leastRole), scaled(Self.roleRange.upperBound))
            // Words still cut in their column come before air around the ones that fit.
            spare -= grow(by: spare, toward: (
                member: min(Self.room(for: needs.member), scaled(Self.widest.member)),
                model: min(Self.room(for: needs.model), scaled(Self.widest.model)),
                reportsTo: min(Self.room(for: needs.reportsTo), scaled(Self.widest.reportsTo)),
                state: state, action: action
            ))
            _ = grow(by: spare, toward: comfortable)
            role = inner - 5 * spacing - (member + (self.model ?? 0) + (self.reportsTo ?? 0) + state + action)
        } else if keepsRoleColumn, withoutReportsTo >= leastRole {
            self.model = model
            state += min(stateLack, withoutReportsTo - narrowestRole)
            role = inner - 4 * spacing - (member + model + state + action)
        } else {
            // The role goes under the name: the member's cell takes the room the others leave.
            // What the cell has beyond its names is the role's, and goes to the state first. A
            // name the mock-up's width holds is never cut to widen the state; a longer one is
            // cut at that width here as it is beside a role column.
            let leastMember = scaled(Self.narrowestStackedMember)
            let names = min(max(leastMember, Self.room(for: needs.member)), comfortable.member)
            let withModel = inner - 3 * spacing - (model + state + action)
            if withModel >= leastMember {
                self.model = model
                state += min(stateLack, max(0, withModel - names))
                member = inner - 3 * spacing - (model + state + action)
            } else {
                let withoutModel = inner - 2 * spacing - (state + action)
                state += min(stateLack, max(0, withoutModel - names))
                member = max(0, inner - 2 * spacing - (state + action))
            }
        }
    }

    /// The whole points a text of some width needs, with one to spare so that a width measured
    /// to the fraction never cuts its own text.
    private static func room(for need: CGFloat) -> CGFloat {
        (need + 1).rounded(.up)
    }

    /// Widens the columns toward some widths with the room given, each in proportion to what it
    /// lacks, in whole points so that no column starts on a fraction.
    /// - Returns: The room used.
    private mutating func grow(by room: CGFloat, toward target: (member: CGFloat, model: CGFloat, reportsTo: CGFloat, state: CGFloat, action: CGFloat)) -> CGFloat {
        let lacks = [
            max(0, target.member - member), max(0, target.model - (model ?? target.model)),
            max(0, target.reportsTo - (reportsTo ?? target.reportsTo)), max(0, target.state - state),
            max(0, target.action - action),
        ]
        let lacking = lacks.reduce(0, +)
        guard room > 0, lacking > 0 else { return 0 }
        let share = min(room, lacking) / lacking
        let given = lacks.map { ($0 * share).rounded(.down) }
        member += given[0]
        model = model.map { $0 + given[1] }
        reportsTo = reportsTo.map { $0 + given[2] }
        state += given[3]
        action += given[4]
        return given.reduce(0, +)
    }

    /// The table's place on a page: its margins and its columns. A page too narrow for the role
    /// column gets smaller margins; a very wide one keeps its content at a readable width,
    /// centered.
    static func layout(pageWidth: CGFloat, needs: HubDetailsNeeds, growth: CGFloat = 1) -> (margin: CGFloat, columns: HubDetailsColumns) {
        let width = min(max(0, pageWidth - 2 * HubDetailsMetrics.margin), (HubDetailsMetrics.maximumContentWidth * growth).rounded())
        let columns = HubDetailsColumns(width: width, needs: needs, growth: growth)
        guard columns.isStacked else { return ((pageWidth - width) / 2, columns) }
        // The smaller margins never bring the role column back: the page would flip between
        // the two shapes as it is resized.
        let narrow = max(0, pageWidth - 2 * HubDetailsMetrics.narrowMargin)
        return (HubDetailsMetrics.narrowMargin, HubDetailsColumns(width: narrow, needs: needs, growth: growth, keepsRoleColumn: false))
    }
}
