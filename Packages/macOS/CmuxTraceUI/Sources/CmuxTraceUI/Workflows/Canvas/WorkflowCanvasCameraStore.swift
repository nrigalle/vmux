/// Where each workflow's canvas was left in this window, so coming back shows the same place.
@MainActor
final class WorkflowCanvasCameraStore {
    private var cameras: [String: WorkflowCanvasCamera] = [:]

    /// The camera a canvas was left with, nil when it was never shown.
    func camera(for key: String) -> WorkflowCanvasCamera? {
        cameras[key]
    }

    /// Remembers where a canvas is.
    func remember(_ camera: WorkflowCanvasCamera, for key: String) {
        cameras[key] = camera
    }
}
