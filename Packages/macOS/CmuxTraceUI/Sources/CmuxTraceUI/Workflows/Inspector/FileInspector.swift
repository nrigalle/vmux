import CmuxTrace
import SwiftUI

/// A file step: read or write a path inside the run's folder.
struct FileInspector: View {
    let file: FileBlock
    let update: (FileBlock) -> Void

    var body: some View {
        let edit = InspectorBinding(block: file, update: update)
        InspectorField(label: String(localized: "trace.inspector.operation", defaultValue: "Operation", bundle: .module)) {
            Picker("", selection: edit(\.operation)) {
                Text(String(localized: "trace.inspector.write", defaultValue: "Write", bundle: .module)).tag(FileBlock.Operation.write)
                Text(String(localized: "trace.inspector.read", defaultValue: "Read", bundle: .module)).tag(FileBlock.Operation.read)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        InspectorField(
            label: String(localized: "trace.inspector.path", defaultValue: "Path", bundle: .module),
            hint: String(localized: "trace.inspector.pathHint", defaultValue: "Relative to the run's folder; the step cannot leave it.", bundle: .module)
        ) {
            TextField("", text: edit(\.path), prompt: Text(verbatim: "notes/summary.md"))
                .textFieldStyle(.roundedBorder)
                .cmuxFont(size: 12, design: .monospaced)
        }
        if file.operation == .write {
            InspectorField(label: String(localized: "trace.inspector.content", defaultValue: "Content", bundle: .module)) {
                InspectorTextBox(text: edit(\.content), height: 120)
            }
        }
        InspectorField(label: String(localized: "trace.inspector.outputVar", defaultValue: "Keep the result as", bundle: .module)) {
            InspectorVariableField(name: edit(\.outputVar))
        }
    }
}
