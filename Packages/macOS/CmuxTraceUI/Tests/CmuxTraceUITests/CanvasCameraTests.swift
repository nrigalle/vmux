import CoreGraphics
import Testing
@testable import CmuxTraceUI

@Suite("Canvas camera")
struct CanvasCameraTests {
    @Test func zoomingKeepsThePointUnderThePointerStill() {
        let camera = WorkflowCanvasCamera(scale: 1, offset: CGPoint(x: 100, y: 50))
        let anchor = CGPoint(x: 400, y: 300)
        let flowPoint = CGPoint(x: (anchor.x - camera.offset.x) / camera.scale, y: (anchor.y - camera.offset.y) / camera.scale)
        let zoomed = camera.zoomed(by: 1.5, around: anchor)
        #expect(zoomed.scale == 1.5)
        #expect(abs(zoomed.offset.x + flowPoint.x * zoomed.scale - anchor.x) < 0.001)
        #expect(abs(zoomed.offset.y + flowPoint.y * zoomed.scale - anchor.y) < 0.001)
    }

    @Test func zoomStaysWithinItsRange() {
        let camera = WorkflowCanvasCamera()
        #expect(camera.zoomed(by: 100, around: .zero).scale == WorkflowCanvasCamera.scaleRange.upperBound)
        #expect(camera.zoomed(by: 0.001, around: .zero).scale == WorkflowCanvasCamera.scaleRange.lowerBound)
    }

    @Test func panningLeavesHalfAViewportAroundTheFlow() {
        let content = CGSize(width: 600, height: 1_200)
        let viewport = CGSize(width: 1_000, height: 700)
        let far = WorkflowCanvasCamera(scale: 1, offset: CGPoint(x: 5_000, y: -5_000)).clamped(content: content, viewport: viewport)
        #expect(far.offset.x == viewport.width / 2)
        #expect(far.offset.y == viewport.height / 2 - content.height)
        let near = WorkflowCanvasCamera(scale: 1, offset: CGPoint(x: 10, y: 20))
        #expect(near.clamped(content: content, viewport: viewport) == near)
    }

    @Test func aWorkflowOpensFittedOnlyWhenThatStaysReadable() {
        let viewport = CGSize(width: 1_000, height: 800)
        #expect(WorkflowCanvasCamera.opening(content: CGSize(width: 600, height: 900), viewport: viewport).scale > 0.75)
        let long = WorkflowCanvasCamera.opening(content: CGSize(width: 600, height: 4_000), viewport: viewport)
        #expect(long.scale == WorkflowCanvasCamera.openingScale)
        #expect(long.offset.y == WorkflowCanvasCamera.fitMargin)
    }

    @Test func fittingShowsTheWholeFlowAtMostActualSize() {
        let tall = WorkflowCanvasCamera.fitting(content: CGSize(width: 600, height: 2_000), viewport: CGSize(width: 1_000, height: 800))
        #expect(tall.scale < 1)
        #expect(abs(2_000 * tall.scale - (800 - 2 * WorkflowCanvasCamera.fitMargin)) < 0.001)
        let small = WorkflowCanvasCamera.fitting(content: CGSize(width: 400, height: 300), viewport: CGSize(width: 1_000, height: 800))
        #expect(small.scale == 1)
        #expect(small.offset.x == 300)
        #expect(small.offset.y == WorkflowCanvasCamera.fitMargin)
    }
}
