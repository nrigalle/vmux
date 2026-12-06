import CoreGraphics
import Testing
@testable import CmuxTraceUI

@Suite("Sidebar split")
struct SidebarSplitTests {
    @Test func theDefaultFitsUpToThreeWorkspaces() {
        let split = TraceSidebarSplit(totalHeight: 800)
        #expect(split.workspacesHeight(preferred: nil, rows: 0) == 80)
        #expect(split.workspacesHeight(preferred: nil, rows: 1) == 80)
        #expect(split.workspacesHeight(preferred: nil, rows: 2) == 128)
        #expect(split.workspacesHeight(preferred: nil, rows: 12) == 176)
    }

    @Test func aChosenHeightStaysWithinTheLimits() {
        let split = TraceSidebarSplit(totalHeight: 800)
        #expect(split.workspacesHeight(preferred: 400, rows: 2) == 400)
        #expect(split.workspacesHeight(preferred: 20, rows: 2) == 80)
        #expect(split.workspacesHeight(preferred: 700, rows: 2) == CGFloat(800 - 8 - 240))
    }

    @Test func aShortSidebarLetsWorkspacesShrinkToItsHeaderBeforeHistory() {
        let split = TraceSidebarSplit(totalHeight: 300)
        #expect(split.workspacesRange.lowerBound == TraceMetrics.sectionHeaderHeight)
        #expect(split.workspacesHeight(preferred: nil, rows: 5) == CGFloat(300 - 8 - 240))
        let tiny = TraceSidebarSplit(totalHeight: 250)
        #expect(tiny.workspacesHeight(preferred: 400, rows: 5) == TraceMetrics.sectionHeaderHeight)
    }
}
