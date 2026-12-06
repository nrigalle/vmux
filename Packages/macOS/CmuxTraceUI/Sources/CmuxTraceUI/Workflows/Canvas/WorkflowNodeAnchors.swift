import SwiftUI

/// Bounds of the canvas's node circles by key, so dashed loop and skip arrows can join them.
///
/// Keys are block ids, `start` and `end`, and `<parallel id>#group` for a parallel group's box.
struct WorkflowNodeAnchors: PreferenceKey {
    static let defaultValue: [String: Anchor<CGRect>] = [:]

    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, next in next }
    }

    /// The key of a parallel group's box.
    static func groupKey(_ parallelID: String) -> String {
        "\(parallelID)#group"
    }
}
