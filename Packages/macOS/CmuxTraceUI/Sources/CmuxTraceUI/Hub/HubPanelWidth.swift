public import SwiftUI

// Item 57: the hub widens as far as the person wants. The host knows the window, so it says
// how wide the hub may show: its area less the terminals' minimum.

extension EnvironmentValues {
    /// The widest the hub may show, in points, given by the host; nil while the host has not
    /// measured its window, and then the width the person set shows.
    @Entry public var hubMaximumWidth: CGFloat?
}
