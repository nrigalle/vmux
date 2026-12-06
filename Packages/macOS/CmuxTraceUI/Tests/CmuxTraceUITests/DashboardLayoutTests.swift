import CoreGraphics
import Testing
@testable import CmuxTraceUI

@Suite("Dashboard layout")
struct DashboardLayoutTests {
    @Test func metricsShareSixThreeOrTwoTracksByWidth() {
        #expect(SessionDashboardLayout(size: CGSize(width: 1_080, height: 900)).metricColumns == 6)
        #expect(SessionDashboardLayout(size: CGSize(width: 1_079, height: 900)).metricColumns == 3)
        #expect(SessionDashboardLayout(size: CGSize(width: 720, height: 900)).metricColumns == 3)
        #expect(SessionDashboardLayout(size: CGSize(width: 719, height: 900)).metricColumns == 2)
    }

    @Test func chartsSitSideBySideFromTheMediumWidth() {
        #expect(SessionDashboardLayout(size: CGSize(width: 720, height: 900)).chartsSideBySide)
        #expect(!SessionDashboardLayout(size: CGSize(width: 719, height: 900)).chartsSideBySide)
    }

    @Test func shortPagesFoldTheCharts() {
        #expect(SessionDashboardLayout(size: CGSize(width: 1_200, height: 719)).trendsFoldedByDefault)
        #expect(!SessionDashboardLayout(size: CGSize(width: 1_200, height: 720)).trendsFoldedByDefault)
    }

    @Test func sixMetricsFillWholeRows() {
        for width in [600.0, 900, 1_200] {
            let layout = SessionDashboardLayout(size: CGSize(width: width, height: 900))
            #expect(layout.metricRows(6) * layout.metricColumns == 6)
        }
    }
}
