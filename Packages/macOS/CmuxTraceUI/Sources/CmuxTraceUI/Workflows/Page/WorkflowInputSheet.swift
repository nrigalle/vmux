import CmuxFoundation
import CmuxTrace
import SwiftUI

/// Fills in the table an input step waits for: one row per item, one field per column.
struct WorkflowInputSheet: View {
    let block: InputBlock
    /// Receives the rows once they pass the table's rules, one dictionary of column values per row.
    let submit: ([[String: String]]) -> Void
    let cancel: () -> Void

    @State private var rows: [[String: String]] = [[:]]
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(block.name)
                    .cmuxFont(size: 15, weight: .semibold)
                    .foregroundStyle(Color.traceText)
                Text(block.message)
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceSecondary)
            }
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                    GridRow {
                        ForEach(block.columns, id: \.key) { column in
                            Text(column.label.isEmpty ? column.key : column.label)
                                .cmuxFont(size: 11, weight: .semibold)
                                .foregroundStyle(Color.traceSecondary)
                        }
                        Color.clear.frame(width: TraceMetrics.rowButtonSize, height: 1)
                    }
                    ForEach(rows.indices, id: \.self) { index in
                        GridRow {
                            ForEach(block.columns, id: \.key) { column in
                                cell(row: index, column: column)
                            }
                            TraceIconButton(systemImage: "minus", help: String(localized: "trace.workflow.removeRow", defaultValue: "Remove this row", bundle: .module)) {
                                rows.remove(at: index)
                            }
                            .disabled(rows.count == 1)
                        }
                    }
                }
            }
            .frame(maxHeight: 320)
            Button(String(localized: "trace.workflow.addRow", defaultValue: "Add row", bundle: .module)) { rows.append([:]) }
                .buttonStyle(.link)
                .cmuxFont(size: 12)
            HStack(spacing: 8) {
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .cmuxFont(size: 12)
                        .foregroundStyle(Color.traceAttention)
                }
                Spacer(minLength: 0)
                Button(String(localized: "trace.newSession.cancel", defaultValue: "Cancel", bundle: .module), action: cancel)
                    .buttonStyle(TraceButtonStyle(kind: .secondary))
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "trace.workflow.submit", defaultValue: "Continue the run", bundle: .module)) {
                    switch InputRowNormalizer().normalize(rows, for: block) {
                    case .success: submit(rows)
                    case let .failure(rejection): problem = rejection.message
                    }
                }
                .buttonStyle(TraceButtonStyle(kind: .primary))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: max(420, CGFloat(block.columns.count) * 170 + 60))
        .cmuxFontMagnificationEnvironment()
    }

    @ViewBuilder
    private func cell(row: Int, column: InputColumn) -> some View {
        let value = Binding { rows[row][column.key] ?? "" } set: { rows[row][column.key] = $0 }
        switch column.kind {
        case .enum:
            Picker("", selection: value) {
                Text("").tag("")
                ForEach(column.options, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .frame(width: 160)
        case .text, .url:
            TextField("", text: value, prompt: column.help.map { Text($0) })
                .textFieldStyle(.roundedBorder)
                .frame(width: 160)
        }
    }
}
