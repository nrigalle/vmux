import CmuxTrace
import SwiftUI

/// A pause: its length in seconds, minutes or hours.
struct WaitInspector: View {
    /// Units offered for the length.
    private enum Unit: Double, CaseIterable {
        case seconds = 1_000
        case minutes = 60_000
        case hours = 3_600_000
    }

    let wait: WaitBlock
    let update: (WaitBlock) -> Void

    var body: some View {
        let unit = Unit.allCases.last { wait.durationMs >= $0.rawValue && wait.durationMs.truncatingRemainder(dividingBy: $0.rawValue) == 0 } ?? .seconds
        InspectorField(label: String(localized: "trace.inspector.duration", defaultValue: "Duration", bundle: .module)) {
            HStack(spacing: 8) {
                TextField("", value: Binding { wait.durationMs / unit.rawValue } set: { setDuration($0 * unit.rawValue) }, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 80)
                Picker("", selection: Binding { unit } set: { setDuration((wait.durationMs / unit.rawValue) * $0.rawValue) }) {
                    Text(String(localized: "trace.inspector.seconds", defaultValue: "seconds", bundle: .module)).tag(Unit.seconds)
                    Text(String(localized: "trace.inspector.minutes", defaultValue: "minutes", bundle: .module)).tag(Unit.minutes)
                    Text(String(localized: "trace.inspector.hours", defaultValue: "hours", bundle: .module)).tag(Unit.hours)
                }
                .labelsHidden()
                .fixedSize()
            }
        }
    }

    private func setDuration(_ milliseconds: Double) {
        var copy = wait
        copy.durationMs = max(0, milliseconds)
        update(copy)
    }
}
