public import SwiftUI

// N17 (lab check 7): the app's window host acts on a first click, the one that also activates
// an inactive window, only over regions marked as title bar controls; any other first click
// just activates the window. The hub's header controls sit at the top of the window like
// title bar controls, so each carries the marker the host hands the hub, and a click on Back
// or Details works the first time, as the accessibility press does.

extension EnvironmentValues {
    /// The host's marker for a control that acts on a first click, drawn behind it; nil where
    /// the host has none.
    @Entry var hubFirstClickMarker: AnyView?
}

extension View {
    /// Marks this header control as one that acts on the click that activates the window.
    func hubFirstClick() -> some View {
        modifier(HubFirstClick())
    }
}

/// Draws the host's marker behind the control, at its size.
private struct HubFirstClick: ViewModifier {
    @Environment(\.hubFirstClickMarker) private var marker

    func body(content: Content) -> some View {
        content.background {
            if let marker { marker }
        }
    }
}
