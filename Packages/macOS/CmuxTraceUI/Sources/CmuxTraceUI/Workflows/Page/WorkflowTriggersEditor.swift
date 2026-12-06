import CmuxFoundation
import CmuxTrace
import SwiftUI

/// The workflow's schedules: when it starts by itself while cmux is open. Each can be paused.
struct WorkflowTriggersEditor: View {
    /// The kinds of schedule offered.
    private enum Kind: Hashable {
        case interval, daily, weekly, monthly
    }

    let triggers: [WorkflowTrigger]
    let update: ([WorkflowTrigger]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(String(localized: "trace.triggers.title", defaultValue: "Schedules", bundle: .module))
                    .cmuxFont(size: 15, weight: .semibold)
                    .foregroundStyle(Color.traceText)
                Text(String(localized: "trace.triggers.subtitle", defaultValue: "The workflow starts by itself in its run folder while cmux is open. Save to apply.", bundle: .module))
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(triggers.enumerated()), id: \.offset) { index, trigger in
                if case let .schedule(recurrence, isEnabled) = trigger {
                    scheduleRow(index: index, recurrence: recurrence, isEnabled: isEnabled)
                }
            }
            Button(String(localized: "trace.triggers.add", defaultValue: "Add schedule", bundle: .module)) {
                update(triggers + [.schedule(recurrence: .daily(atMinute: 9 * 60), isEnabled: true)])
            }
            .buttonStyle(.link)
            .cmuxFont(size: 12)
        }
        .padding(16)
        .frame(width: 380)
        .cmuxFontMagnificationEnvironment()
    }

    private func scheduleRow(index: Int, recurrence: ScheduleRecurrence, isEnabled: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Toggle("", isOn: Binding { isEnabled } set: { replace(index, with: .schedule(recurrence: recurrence, isEnabled: $0)) })
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                Picker("", selection: Binding { kind(of: recurrence) } set: { set(index, recurrence: defaultRecurrence($0, from: recurrence), isEnabled: isEnabled) }) {
                    Text(String(localized: "trace.triggers.every", defaultValue: "Every", bundle: .module)).tag(Kind.interval)
                    Text(String(localized: "trace.triggers.daily", defaultValue: "Every day", bundle: .module)).tag(Kind.daily)
                    Text(String(localized: "trace.triggers.weekly", defaultValue: "Some days", bundle: .module)).tag(Kind.weekly)
                    Text(String(localized: "trace.triggers.monthly", defaultValue: "Every month", bundle: .module)).tag(Kind.monthly)
                }
                .labelsHidden()
                .fixedSize()
                Spacer(minLength: 4)
                TraceIconButton(systemImage: "minus", help: String(localized: "trace.triggers.remove", defaultValue: "Remove this schedule", bundle: .module)) {
                    var copy = triggers
                    copy.remove(at: index)
                    update(copy)
                }
            }
            details(index: index, recurrence: recurrence, isEnabled: isEnabled)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius).fill(Color.traceControl))
        .opacity(isEnabled ? 1 : 0.6)
    }

    @ViewBuilder
    private func details(index: Int, recurrence: ScheduleRecurrence, isEnabled: Bool) -> some View {
        switch recurrence {
        case let .interval(everyMs):
            let (value, unit) = IntervalUnit.split(everyMs)
            HStack(spacing: 8) {
                TextField("", value: Binding { value } set: { set(index, recurrence: .interval(everyMs: unit.milliseconds(of: $0)), isEnabled: isEnabled) }, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 70)
                Picker("", selection: Binding { unit } set: { set(index, recurrence: .interval(everyMs: $0.milliseconds(of: value)), isEnabled: isEnabled) }) {
                    ForEach(IntervalUnit.allCases, id: \.self) { Text(unitTitle($0)).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
        case let .daily(atMinute):
            timePicker(atMinute) { set(index, recurrence: .daily(atMinute: $0), isEnabled: isEnabled) }
        case let .weekly(weekdays, atMinute):
            HStack(spacing: 4) {
                ForEach(0..<7, id: \.self) { day in
                    let isOn = weekdays.contains(day)
                    Button {
                        let days = isOn ? weekdays.filter { $0 != day } : (weekdays + [day]).sorted()
                        set(index, recurrence: .weekly(weekdays: days, atMinute: atMinute), isEnabled: isEnabled)
                    } label: {
                        Text(Calendar.current.veryShortWeekdaySymbols[day])
                            .cmuxFont(size: 11, weight: .semibold)
                            .foregroundStyle(isOn ? Color.white : Color.traceSecondary)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(isOn ? Color.tracePrimaryFill : Color.traceControl))
                    }
                    .buttonStyle(.plain)
                }
            }
            timePicker(atMinute) { set(index, recurrence: .weekly(weekdays: weekdays, atMinute: $0), isEnabled: isEnabled) }
        case let .monthly(day, atMinute):
            HStack(spacing: 8) {
                Stepper(value: Binding { day } set: { set(index, recurrence: .monthly(day: $0, atMinute: atMinute), isEnabled: isEnabled) }, in: 1...31) {
                    Text(String.localizedStringWithFormat(
                        String(localized: "trace.triggers.dayOfMonth", defaultValue: "Day %lld", bundle: .module),
                        Int64(day)
                    ))
                    .cmuxFont(size: 12, monospacedDigit: true)
                }
                timePicker(atMinute) { set(index, recurrence: .monthly(day: day, atMinute: $0), isEnabled: isEnabled) }
            }
        }
    }

    /// A time of day as minutes after midnight.
    private func timePicker(_ atMinute: Int, change: @escaping (Int) -> Void) -> some View {
        let calendar = Calendar.current
        let midnight = calendar.startOfDay(for: Date())
        return DatePicker(
            "",
            selection: Binding {
                midnight.addingTimeInterval(TimeInterval(atMinute * 60))
            } set: { date in
                let parts = calendar.dateComponents([.hour, .minute], from: date)
                change((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
            },
            displayedComponents: .hourAndMinute
        )
        .labelsHidden()
        .fixedSize()
    }

    private func kind(of recurrence: ScheduleRecurrence) -> Kind {
        switch recurrence {
        case .interval: return .interval
        case .daily: return .daily
        case .weekly: return .weekly
        case .monthly: return .monthly
        }
    }

    /// A new recurrence of `kind`, keeping the time of day when there was one.
    private func defaultRecurrence(_ kind: Kind, from recurrence: ScheduleRecurrence) -> ScheduleRecurrence {
        let atMinute: Int
        switch recurrence {
        case let .daily(minute), let .weekly(_, minute), let .monthly(_, minute): atMinute = minute
        case .interval: atMinute = 9 * 60
        }
        switch kind {
        case .interval: return .interval(everyMs: IntervalUnit.hours.milliseconds)
        case .daily: return .daily(atMinute: atMinute)
        case .weekly: return .weekly(weekdays: [1, 2, 3, 4, 5], atMinute: atMinute)
        case .monthly: return .monthly(day: 1, atMinute: atMinute)
        }
    }

    private func unitTitle(_ unit: IntervalUnit) -> String {
        switch unit {
        case .seconds: return String(localized: "trace.inspector.seconds", defaultValue: "seconds", bundle: .module)
        case .minutes: return String(localized: "trace.inspector.minutes", defaultValue: "minutes", bundle: .module)
        case .hours: return String(localized: "trace.inspector.hours", defaultValue: "hours", bundle: .module)
        case .days: return String(localized: "trace.triggers.days", defaultValue: "days", bundle: .module)
        case .weeks: return String(localized: "trace.triggers.weeks", defaultValue: "weeks", bundle: .module)
        }
    }

    private func set(_ index: Int, recurrence: ScheduleRecurrence, isEnabled: Bool) {
        replace(index, with: .schedule(recurrence: recurrence, isEnabled: isEnabled))
    }

    private func replace(_ index: Int, with trigger: WorkflowTrigger) {
        guard triggers.indices.contains(index) else { return }
        var copy = triggers
        copy[index] = trigger
        update(copy)
    }
}
