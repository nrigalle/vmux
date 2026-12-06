import SwiftUI

/// The small, still state mark of an agent: amber dot when it needs you, blue dot while it
/// runs, grey ring when idle, faint dot when unknown.
struct AgentGlyph: View {
    /// What the mark shows.
    enum State: Equatable {
        case needsInput, running, idle, none
    }

    let state: State

    var body: some View {
        Group {
            switch state {
            case .needsInput:
                Circle().fill(Color.traceAttention).frame(width: 6, height: 6)
            case .running:
                Circle().fill(Color.traceRunning).frame(width: 6, height: 6)
            case .idle:
                Circle().strokeBorder(Color.traceMuted, lineWidth: 1.5).frame(width: 8, height: 8)
            case .none:
                Circle().fill(Color.traceMuted.opacity(0.8)).frame(width: 4, height: 4)
            }
        }
        .frame(width: 12, height: 18)
    }
}
