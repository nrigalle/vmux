import CmuxFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Adds a workspace: the folder its sessions start in, and the name shown for it.
struct AddWorkspaceSheet: View {
    let create: (_ name: String, _ folder: String) -> Void
    let cancel: () -> Void

    @State private var folderText = ""
    @State private var name = ""
    @State private var isChoosingFolder = false

    var body: some View {
        let folder = FolderPath(folderText)
        let isValid = folder.isExistingDirectory
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(String(localized: "trace.addWorkspace.title", defaultValue: "New workspace", bundle: .module))
                    .cmuxFont(size: 15, weight: .semibold)
                    .foregroundStyle(Color.traceText)
                Text(String(localized: "trace.addWorkspace.subtitle", defaultValue: "A folder you work in. The sessions you add start there.", bundle: .module))
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceSecondary)
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    label(String(localized: "trace.addWorkspace.folder", defaultValue: "Folder", bundle: .module))
                    HStack(spacing: 6) {
                        TextField("", text: $folderText, prompt: Text(verbatim: "~/Projects"))
                            .textFieldStyle(.roundedBorder)
                        Button(String(localized: "trace.addWorkspace.choose", defaultValue: "Choose…", bundle: .module)) {
                            isChoosingFolder = true
                        }
                    }
                }
                GridRow {
                    label(String(localized: "trace.addWorkspace.name", defaultValue: "Name", bundle: .module))
                    TextField("", text: $name, prompt: Text(verbatim: isValid ? folder.name : ""))
                        .textFieldStyle(.roundedBorder)
                }
            }
            HStack(spacing: 8) {
                if !folder.path.isEmpty, !isValid {
                    Label(String(localized: "trace.addWorkspace.missingFolder", defaultValue: "No folder at this path.", bundle: .module), systemImage: "exclamationmark.triangle")
                        .cmuxFont(size: 12)
                        .foregroundStyle(Color.traceAttention)
                }
                Spacer(minLength: 0)
                Button(String(localized: "trace.addWorkspace.cancel", defaultValue: "Cancel", bundle: .module), action: cancel)
                    .buttonStyle(TraceButtonStyle(kind: .secondary))
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "trace.addWorkspace.create", defaultValue: "Add workspace", bundle: .module)) {
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    create(trimmed.isEmpty ? folder.name : trimmed, folder.path)
                }
                .buttonStyle(TraceButtonStyle(kind: .primary))
                .keyboardShortcut(.defaultAction)
                .disabled(!isValid)
            }
        }
        .padding(20)
        .frame(width: 480)
        .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
            if case let .success(url) = result { folderText = url.path }
        }
        .fileDialogDefaultDirectory(isValid ? URL(fileURLWithPath: folder.path) : FileManager.default.homeDirectoryForCurrentUser)
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .cmuxFont(size: 12)
            .foregroundStyle(Color.traceSecondary)
            .gridColumnAlignment(.trailing)
    }
}
