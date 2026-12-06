import CmuxFoundation
import CmuxTrace
import SwiftUI

/// An input table: the message, the columns you fill in, and the variable that keeps the rows.
struct InputInspector: View {
    let input: InputBlock
    let update: (InputBlock) -> Void

    var body: some View {
        let edit = InspectorBinding(block: input, update: update)
        InspectorField(label: String(localized: "trace.inspector.message", defaultValue: "Message", bundle: .module)) {
            InspectorTextBox(text: edit(\.message), height: 64)
        }
        InspectorField(label: String(localized: "trace.inspector.columns", defaultValue: "Columns", bundle: .module)) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(input.columns.indices, id: \.self) { index in
                    column(index)
                }
                Button(String(localized: "trace.inspector.addColumn", defaultValue: "Add column", bundle: .module)) {
                    var copy = input
                    copy.columns.append(InputColumn(key: "column\(input.columns.count + 1)", label: "", kind: .text))
                    update(copy)
                }
                .buttonStyle(.link)
                .cmuxFont(size: 12)
            }
        }
        InspectorField(label: String(localized: "trace.inspector.outputVar", defaultValue: "Keep the result as", bundle: .module)) {
            InspectorVariableField(name: edit(\.outputVar), prompt: "rows")
        }
    }

    private func column(_ index: Int) -> some View {
        let edit = InspectorBinding(block: input.columns[index]) { column in
            guard input.columns.indices.contains(index) else { return }
            var copy = input
            copy.columns[index] = column
            update(copy)
        }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                TextField("", text: edit(\.label), prompt: Text(String(localized: "trace.inspector.columnLabel", defaultValue: "Label", bundle: .module)))
                    .textFieldStyle(.roundedBorder)
                TextField("", text: edit(\.key), prompt: Text(verbatim: "key"))
                    .textFieldStyle(.roundedBorder)
                    .cmuxFont(size: 12, design: .monospaced)
                    .frame(width: 90)
                Picker("", selection: edit(\.kind)) {
                    Text(String(localized: "trace.inspector.columnText", defaultValue: "Text", bundle: .module)).tag(InputColumn.Kind.text)
                    Text(verbatim: "URL").tag(InputColumn.Kind.url)
                    Text(String(localized: "trace.inspector.columnChoice", defaultValue: "Choice", bundle: .module)).tag(InputColumn.Kind.enum)
                }
                .labelsHidden()
                .fixedSize()
                TraceIconButton(systemImage: "minus", help: String(localized: "trace.inspector.removeColumn", defaultValue: "Remove this column", bundle: .module)) {
                    var copy = input
                    copy.columns.remove(at: index)
                    update(copy)
                }
            }
            HStack(spacing: 8) {
                Toggle(String(localized: "trace.inspector.required", defaultValue: "Required", bundle: .module), isOn: edit(\.isRequired))
                    .toggleStyle(.checkbox)
                    .cmuxFont(size: 12)
                if input.columns[index].kind == .enum {
                    TextField("", text: Binding {
                        input.columns[index].options.joined(separator: ", ")
                    } set: { text in
                        edit(\.options).wrappedValue = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    }, prompt: Text(String(localized: "trace.inspector.options", defaultValue: "Options, separated by commas", bundle: .module)))
                    .textFieldStyle(.roundedBorder)
                }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius).fill(Color.traceControl))
    }
}
