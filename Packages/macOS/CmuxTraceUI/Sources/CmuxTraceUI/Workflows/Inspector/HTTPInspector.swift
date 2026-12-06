import CmuxFoundation
import CmuxTrace
import SwiftUI

/// An HTTP request: method, URL, headers, body and the variable that keeps the response.
struct HTTPInspector: View {
    let request: HTTPBlock
    let update: (HTTPBlock) -> Void

    var body: some View {
        let edit = InspectorBinding(block: request, update: update)
        HStack(alignment: .top, spacing: 8) {
            InspectorField(label: String(localized: "trace.inspector.method", defaultValue: "Method", bundle: .module)) {
                Picker("", selection: edit(\.method)) {
                    ForEach(HTTPBlock.Method.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
            }
            .frame(width: 96)
            InspectorField(label: "URL") {
                TextField("", text: edit(\.url), prompt: Text(verbatim: "https://"))
                    .textFieldStyle(.roundedBorder)
            }
        }
        InspectorField(label: String(localized: "trace.inspector.headers", defaultValue: "Headers", bundle: .module)) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(request.headers.indices, id: \.self) { index in
                    HStack(spacing: 4) {
                        TextField("", text: header(index, \.name), prompt: Text(verbatim: "Authorization"))
                            .textFieldStyle(.roundedBorder)
                        TextField("", text: header(index, \.value), prompt: Text(verbatim: "Bearer ${vars.token}"))
                            .textFieldStyle(.roundedBorder)
                        TraceIconButton(
                            systemImage: "minus",
                            help: String(localized: "trace.inspector.removeHeader", defaultValue: "Remove this header", bundle: .module)
                        ) {
                            var copy = request
                            copy.headers.remove(at: index)
                            update(copy)
                        }
                    }
                }
                Button(String(localized: "trace.inspector.addHeader", defaultValue: "Add header", bundle: .module)) {
                    var copy = request
                    copy.headers.append(HTTPBlock.Header(name: "", value: ""))
                    update(copy)
                }
                .buttonStyle(.link)
                .cmuxFont(size: 12)
            }
        }
        if request.method != .get {
            InspectorField(label: String(localized: "trace.inspector.body", defaultValue: "Body", bundle: .module)) {
                InspectorTextBox(text: Binding { request.body ?? "" } set: { value in
                    var copy = request
                    copy.body = value.isEmpty ? nil : value
                    update(copy)
                }, isCode: true)
            }
        }
        InspectorField(label: String(localized: "trace.inspector.outputVar", defaultValue: "Keep the result as", bundle: .module)) {
            InspectorVariableField(name: edit(\.outputVar))
        }
    }

    private func header(_ index: Int, _ keyPath: WritableKeyPath<HTTPBlock.Header, String>) -> Binding<String> {
        Binding {
            request.headers.indices.contains(index) ? request.headers[index][keyPath: keyPath] : ""
        } set: { value in
            guard request.headers.indices.contains(index) else { return }
            var copy = request
            copy.headers[index][keyPath: keyPath] = value
            update(copy)
        }
    }
}
