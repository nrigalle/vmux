import CmuxFoundation
import SwiftUI

/// The glyph of a ``WorkflowGlyphState``, drawn still: a running step shows an arc, not a spinner.
struct WorkflowStateGlyph: View {
    let state: WorkflowGlyphState
    var size: CGFloat = 14

    var body: some View {
        Group {
            switch state {
            case .running:
                ZStack {
                    Circle().stroke(state.tint.opacity(0.25), lineWidth: 1.6)
                    Circle()
                        .trim(from: 0, to: 0.62)
                        .stroke(state.tint, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .padding(size * 0.1)
            default:
                Image(systemName: symbol)
                    .resizable()
                    .scaledToFit()
                    .fontWeight(.medium)
                    .foregroundStyle(state.tint)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(state.word)
    }

    private var symbol: String {
        switch state {
        case .pending: return "circle"
        case .queued: return "clock"
        case .running: return "circle"
        case .judging: return "diamond"
        case .needsYou: return "exclamationmark.circle"
        case .done: return "checkmark.circle"
        case .failed: return "xmark.circle"
        case .skipped: return "minus.circle"
        case .stopped: return "stop.circle"
        case .dormant: return "moon"
        case .resuming: return "arrow.clockwise"
        }
    }
}
