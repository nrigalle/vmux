import SwiftUI

/// The flow's natural size, before the camera scales it.
struct WorkflowCanvasContentSize: PreferenceKey {
    static let defaultValue: CGSize = .zero

    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        value = nextValue()
    }
}
