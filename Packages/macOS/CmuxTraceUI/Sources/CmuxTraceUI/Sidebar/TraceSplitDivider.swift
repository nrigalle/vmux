internal import AppKit
import CmuxFoundation
import SwiftUI

/// The draggable line between the Workspaces and History panes: an 8 pt band with a hairline and a
/// small grip, 12 pt to grab. Dragging moves it, double-click resets it, and when focused the arrow
/// keys move it by 16 pt (48 pt with Shift), Home and End to either limit.
struct TraceSplitDivider: View {
    /// Keyboard steps, in points.
    private static let step: CGFloat = 16
    private static let largeStep: CGFloat = 48

    /// Height of the pane above, in points.
    let height: CGFloat
    /// Smallest and largest heights the pane above may take now.
    let range: ClosedRange<CGFloat>
    /// Sets the pane's height, already clamped to `range`.
    let resize: (CGFloat) -> Void
    /// Back to the default split.
    let reset: () -> Void

    @State private var isHovering = false
    @State private var dragStart: CGFloat?
    @FocusState private var isFocused: Bool

    var body: some View {
        let isDragging = dragStart != nil
        ZStack {
            Rectangle()
                .fill(isDragging ? Color.traceAccent : Color.traceSeparator)
                .frame(height: 1)
            Capsule()
                .fill(isHovering || isDragging || isFocused ? Color.traceAccent : Color.traceSecondary.opacity(0.6))
                .frame(width: 24, height: 3)
        }
        .frame(height: TraceMetrics.splitDividerHeight)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .padding(.vertical, -2)
        .onHover { inside in
            isHovering = inside
            if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let start = dragStart ?? height
                    dragStart = start
                    resize(clamped(start + value.translation.height))
                }
                .onEnded { _ in dragStart = nil }
        )
        .simultaneousGesture(TapGesture(count: 2).onEnded(reset))
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.upArrow, .downArrow, .home, .end]) { press in
            let step = press.modifiers.contains(.shift) ? Self.largeStep : Self.step
            switch press.key {
            case .upArrow: resize(clamped(height - step))
            case .downArrow: resize(clamped(height + step))
            case .home: resize(range.lowerBound)
            default: resize(range.upperBound)
            }
            return .handled
        }
        .help(String(localized: "trace.sidebar.dividerHelp", defaultValue: "Drag to resize. Double-click to reset.", bundle: .module))
        .accessibilityElement()
        .accessibilityLabel(String(localized: "trace.sidebar.divider", defaultValue: "Workspace and history divider", bundle: .module))
        .accessibilityValue(String.localizedStringWithFormat(
            String(localized: "trace.sidebar.dividerValue", defaultValue: "Workspaces %lld points high", bundle: .module),
            Int64(height.rounded())
        ))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: resize(clamped(height + Self.step))
            case .decrement: resize(clamped(height - Self.step))
            @unknown default: break
            }
        }
    }

    private func clamped(_ value: CGFloat) -> CGFloat {
        min(max(value, range.lowerBound), range.upperBound)
    }
}
