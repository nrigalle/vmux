import CmuxFoundation
import CmuxTrace
import SwiftUI

/// Starts sessions in a workspace's folder: name, agent, model, effort, permissions, count, first prompt.
struct NewSessionSheet: View {
    let target: NewSessionTarget
    let loadCodexModels: @MainActor () async -> [AgentModelOption]
    let start: (NewSessionRequest) -> Void
    let cancel: () -> Void
    /// The dismiss button's title: Cancel, or Back when another window's step shows this one.
    let cancelTitle: String?

    @State private var request: NewSessionRequest
    /// Codex choices once the CLI answered, nil until Codex is first picked.
    @State private var codexModels: [AgentModelOption]?
    @FocusState private var isNameFocused: Bool
    private let format = TraceFormat()

    init(
        target: NewSessionTarget,
        permissionMode: ClaudePermissionMode,
        loadCodexModels: @escaping @MainActor () async -> [AgentModelOption],
        start: @escaping (NewSessionRequest) -> Void,
        cancel: @escaping () -> Void,
        cancelTitle: String? = nil
    ) {
        self.target = target
        self.loadCodexModels = loadCodexModels
        self.start = start
        self.cancel = cancel
        self.cancelTitle = cancelTitle
        _request = State(initialValue: NewSessionRequest(provider: .claude, folder: target.folder, permissionMode: permissionMode))
    }

    var body: some View {
        let folderExists = FolderPath(target.folder).isExistingDirectory
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(String(localized: "trace.newSession.title", defaultValue: "New session", bundle: .module))
                    .cmuxFont(size: 15, weight: .semibold)
                    .foregroundStyle(Color.traceText)
                Text(verbatim: "\(target.workspaceTitle) · \(format.abbreviatedPath(target.folder))")
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Picker("", selection: providerBinding) {
                ForEach(SessionProvider.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            NewSessionOptionsGrid(
                request: $request,
                models: models,
                isLoadingModels: request.provider == .codex && codexModels == nil,
                isNameFocused: $isNameFocused
            )
            VStack(alignment: .leading, spacing: 6) {
                Text(String(localized: "trace.newSession.prompt", defaultValue: "First prompt", bundle: .module))
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceSecondary)
                TextEditor(text: $request.prompt)
                    .cmuxFont(size: 12)
                    .frame(height: 72)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius).fill(Color.traceField))
                    .overlay(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius).strokeBorder(Color.traceSeparator))
            }
            HStack(spacing: 8) {
                if !folderExists {
                    Label(String(localized: "trace.newSession.missingFolder", defaultValue: "This workspace's folder no longer exists.", bundle: .module), systemImage: "exclamationmark.triangle")
                        .cmuxFont(size: 12)
                        .foregroundStyle(Color.traceAttention)
                }
                Spacer(minLength: 0)
                Button(cancelTitle ?? String(localized: "trace.newSession.cancel", defaultValue: "Cancel", bundle: .module), action: cancel)
                    .buttonStyle(TraceButtonStyle(kind: .secondary))
                    .keyboardShortcut(.cancelAction)
                Button(startTitle) { start(request) }
                    .buttonStyle(TraceButtonStyle(kind: .primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(!folderExists)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear { isNameFocused = true }
        .task(id: request.provider) {
            guard request.provider == .codex, codexModels == nil else { return }
            codexModels = await loadCodexModels()
        }
    }

    /// Models of the chosen agent, account default first.
    private var models: [AgentModelOption] {
        switch request.provider {
        case .claude: return AgentModelOption.claudeModels
        case .codex: return codexModels ?? AgentModelOption.codexChoices(listed: [], defaultModelID: nil)
        }
    }

    private var startTitle: String {
        request.count > 1
            ? String.localizedStringWithFormat(String(localized: "trace.newSession.startMany", defaultValue: "Start %lld sessions", bundle: .module), Int64(request.count))
            : String(localized: "trace.newSession.start", defaultValue: "Start session", bundle: .module)
    }

    /// Switching agent resets the model and effort, which do not carry across providers, and
    /// keeps bypass as bypass while Codex's other modes fold into its default.
    private var providerBinding: Binding<SessionProvider> {
        Binding {
            request.provider
        } set: { provider in
            guard provider != request.provider else { return }
            request.provider = provider
            request.model = nil
            request.effort = nil
            if provider == .codex, request.permissionMode != .bypassPermissions {
                request.permissionMode = .default
            }
        }
    }
}
