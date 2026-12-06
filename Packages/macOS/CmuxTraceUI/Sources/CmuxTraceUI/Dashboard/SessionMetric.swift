import SwiftUI

/// One summary figure of the dashboard: what it measures, its value, and a short note.
struct SessionMetric: Identifiable, Equatable {
    let id: String
    let systemImage: String
    let label: String
    let value: String
    /// Detail under the value, empty for none.
    let note: String
    /// Color of the note: tertiary, or a state color when the note carries a warning in words.
    var noteTint: Color = .traceTertiary
}
