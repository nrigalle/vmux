import CoreGraphics

/// Sizes of the Details page, in points, as its mock-up gives them.
enum HubDetailsMetrics {
    /// Space between the page's edge and its content, left and right.
    static let margin: CGFloat = 32
    /// The same on a page too narrow for the table's columns.
    static let narrowMargin: CGFloat = 20
    /// Space above the title and under the last row.
    static let verticalMargin: CGFloat = 28
    /// Space between the header, the brief and the table.
    static let sectionSpacing: CGFloat = 22
    /// The widest the content gets; a wider page centers it.
    static let maximumContentWidth: CGFloat = 1_160
    /// Height of a member's row and of the table's header row, each without its hairline.
    static let rowHeight: CGFloat = 56
    static let headerRowHeight: CGFloat = 28
    /// Space between two columns.
    static let columnSpacing: CGFloat = 16
    /// Space between a row's edge and its first and last columns.
    static let rowInset: CGFloat = 12
    /// Side of a member's disc.
    static let avatarSize: CGFloat = 30
    /// Space between the pieces of a member's cell: connector, disc, name, label.
    static let memberSpacing: CGFloat = 10
    /// The connector that ties a member to the one above it: its box, and the room around it.
    static let elbowSize = CGSize(width: 14, height: 20)
    static let elbowLeading: CGFloat = 12
    static let elbowTrailing: CGFloat = 2
    /// How far the connector's box stands above the row's middle.
    static let elbowLift: CGFloat = 16
    /// How much further each level sits.
    static let levelIndent: CGFloat = 28
    /// Levels drawn; a member further down is drawn at the last one, so a long chain never
    /// pushes names out of their column. Its "Reports to" still says the truth.
    static let maximumDrawnDepth = 4
    /// Side of the dot or glyph that says a state, and the room before its word.
    static let stateMarkSize: CGFloat = 7
    static let stateMarkSpacing: CGFloat = 6
    /// How often a state that counts time is drawn again, in seconds: often enough for the
    /// minute a task has to start.
    static let stateRefreshInterval: Double = 15
    /// Size of a state's word where its column cannot hold it on one line at the text's own
    /// 13 points: small enough for every state to fit the narrowest column on two lines.
    static let narrowStateTextSize: CGFloat = 11
    /// Height of a line of the title, of 12 pt and of 11 pt text: 1.4 times the size, in whole
    /// points as the mock-up's browser lays them out.
    static let titleLineHeight: CGFloat = 28
    static let captionLineHeight: CGFloat = 16
    static let smallLineHeight: CGFloat = 15
    /// What the same rule adds between lines of 13 pt text: 18 points a line, 16 of them the font's.
    static let textLineSpacing: CGFloat = 2
    /// Space between a row's "…" menu and the words of its action.
    static let moreSpacing: CGFloat = 4
    /// Room the action's column keeps before its words, so that the "…" menu, which overflows
    /// the column toward the state, never sits on the state's word.
    static let moreClearance: CGFloat = 8

    /// How much the heights and widths that hold text grow with the app's font magnification:
    /// with it above 100 %, never under 1, so smaller text keeps the mock-up's own sizes.
    /// - Parameter percent: The magnification, 100 for none.
    static func growth(percent: Int) -> CGFloat {
        max(1, CGFloat(percent) / 100)
    }

    /// What stands before a member's disc at a depth: nothing at the top, else the connector
    /// and its room.
    static func indent(atDepth depth: Int) -> CGFloat {
        let drawn = min(depth, maximumDrawnDepth)
        guard drawn > 0 else { return 0 }
        return elbowLeading + CGFloat(drawn - 1) * levelIndent + elbowSize.width + elbowTrailing + memberSpacing
    }
}

/// Sizes of the label after a member's name.
enum HubDetailsTagMetrics {
    static let horizontalPadding: CGFloat = 6
    /// The line of its 10 pt text, and the label around it: a point above and under the line.
    static let lineHeight: CGFloat = 14
    static let height: CGFloat = 16
    static let cornerRadius: CGFloat = 4
}
