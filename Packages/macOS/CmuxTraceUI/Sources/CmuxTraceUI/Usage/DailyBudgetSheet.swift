import CmuxFoundation
import SwiftUI

/// Sets the daily budget the Usage menu measures today's spend against, or removes it.
struct DailyBudgetSheet: View {
    /// The budget now, in US dollars, nil when none is set.
    let current: Double?
    /// Saves an amount, or nil for no budget.
    let save: (Double?) -> Void
    let cancel: () -> Void

    @State private var amountText = ""
    @FocusState private var isAmountFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(String(localized: "trace.usage.budgetTitle", defaultValue: "Daily budget", bundle: .module))
                    .cmuxFont(size: 15, weight: .semibold)
                    .foregroundStyle(Color.traceText)
                Text(String(localized: "trace.usage.budgetSubtitle", defaultValue: "The Usage menu shows today’s spend against it. Nothing is stopped when it is passed.", bundle: .module))
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextField("", text: $amountText, prompt: Text(String(localized: "trace.usage.budgetPlaceholder", defaultValue: "Amount in USD", bundle: .module)))
                .textFieldStyle(.roundedBorder)
                .focused($isAmountFocused)
                .onSubmit(saveAmount)
            HStack(spacing: 8) {
                Button(String(localized: "trace.usage.budgetClear", defaultValue: "No budget", bundle: .module)) { save(nil) }
                    .buttonStyle(TraceButtonStyle(kind: .secondary))
                    .disabled(current == nil)
                Spacer(minLength: 0)
                Button(String(localized: "trace.addWorkspace.cancel", defaultValue: "Cancel", bundle: .module), action: cancel)
                    .buttonStyle(TraceButtonStyle(kind: .secondary))
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "trace.usage.budgetSave", defaultValue: "Save", bundle: .module), action: saveAmount)
                    .buttonStyle(TraceButtonStyle(kind: .primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(parsedAmount == nil)
            }
        }
        .padding(20)
        .frame(width: 360)
        .onAppear {
            amountText = current.map { $0.formatted(.number.precision(.fractionLength(0...2))) } ?? ""
            isAmountFocused = true
        }
    }

    /// The typed amount when it is a positive number.
    private var parsedAmount: Double? {
        (try? Double(amountText.trimmingCharacters(in: .whitespaces), format: .number)).flatMap { $0 > 0 ? $0 : nil }
    }

    private func saveAmount() {
        guard let amount = parsedAmount else { return }
        save(amount)
    }
}
