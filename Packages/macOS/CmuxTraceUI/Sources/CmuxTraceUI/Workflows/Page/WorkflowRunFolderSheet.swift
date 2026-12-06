import CmuxFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Asks where a workflow runs: the folder its sessions, scripts and files start in.
struct WorkflowRunFolderSheet: View {
    let initialFolder: String
    let run: (String) -> Void
    let cancel: () -> Void

    @State private var folderText = ""
    @State private var isChoosing = false

    var body: some View {
        let folder = FolderPath(folderText)
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(String(localized: "trace.workflow.folderTitle", defaultValue: "Where should it run?", bundle: .module))
                    .cmuxFont(size: 15, weight: .semibold)
                    .foregroundStyle(Color.traceText)
                Text(String(localized: "trace.workflow.folderSubtitle", defaultValue: "Sessions, scripts and files start in this folder. The next runs use it too.", bundle: .module))
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceSecondary)
            }
            HStack(spacing: 6) {
                TextField("", text: $folderText, prompt: Text(verbatim: "~/Projects"))
                    .textFieldStyle(.roundedBorder)
                Button(String(localized: "trace.addWorkspace.choose", defaultValue: "Choose…", bundle: .module)) { isChoosing = true }
            }
            HStack(spacing: 8) {
                if !folder.path.isEmpty, !folder.isExistingDirectory {
                    Label(String(localized: "trace.addWorkspace.missingFolder", defaultValue: "No folder at this path.", bundle: .module), systemImage: "exclamationmark.triangle")
                        .cmuxFont(size: 12)
                        .foregroundStyle(Color.traceAttention)
                }
                Spacer(minLength: 0)
                Button(String(localized: "trace.newSession.cancel", defaultValue: "Cancel", bundle: .module), action: cancel)
                    .buttonStyle(TraceButtonStyle(kind: .secondary))
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "trace.workflow.run", defaultValue: "Run workflow", bundle: .module)) { run(folder.path) }
                    .buttonStyle(TraceButtonStyle(kind: .primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(!folder.isExistingDirectory)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear { folderText = initialFolder }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.folder]) { result in
            if case let .success(url) = result { folderText = url.path }
        }
        .cmuxFontMagnificationEnvironment()
    }
}
