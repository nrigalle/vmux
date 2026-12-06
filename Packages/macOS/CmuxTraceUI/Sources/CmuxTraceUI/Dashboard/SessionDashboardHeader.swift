internal import AppKit
import CmuxFoundation
import CmuxTrace
import SwiftUI

/// The dashboard's top: back to History, the session's name (renamed in place), Resume and More,
/// then one line of where and how it ran.
struct SessionDashboardHeader: View {
    /// What the header's buttons do.
    struct Actions {
        let resume: () -> Void
        /// Copies the conversation; true when something was copied.
        let copyChat: () async -> Bool
        let togglePin: () -> Void
        /// Names the session; nil or blank restores its automatic title.
        let rename: (String?) -> Void
        let close: () -> Void
    }

    let summary: SessionSummary
    let customName: String?
    let isPinned: Bool
    /// Provider, model, folder, branch and start.
    let meta: String
    let actions: Actions

    @State private var draftName = ""
    @State private var isRenaming = false
    @State private var copyFeedback: CopyFeedback?
    @FocusState private var isNameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Button(action: actions.close) {
                    Label(String(localized: "trace.dashboard.back", defaultValue: "History", bundle: .module), systemImage: "chevron.left")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(TraceButtonStyle(kind: .secondary))
                .help(String(localized: "trace.dashboard.backHelp", defaultValue: "Back to the terminals", bundle: .module))
                title
                if let copyFeedback {
                    Text(copyFeedback == .copied
                        ? String(localized: "trace.history.copied", defaultValue: "Copied", bundle: .module)
                        : String(localized: "trace.history.nothingToCopy", defaultValue: "Nothing to copy", bundle: .module))
                        .cmuxFont(size: 12)
                        .foregroundStyle(copyFeedback == .copied ? Color.traceSuccess : Color.traceSecondary)
                        .transition(.opacity)
                }
                Spacer(minLength: 8)
                Button(action: actions.resume) {
                    Label(String(localized: "trace.history.resume", defaultValue: "Resume", bundle: .module), systemImage: "play.fill")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(TraceButtonStyle(kind: .primary))
                moreMenu
            }
            Text(meta)
                .cmuxFont(size: 12)
                .foregroundStyle(Color.traceSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
        .task(id: copyFeedback) {
            guard copyFeedback != nil else { return }
            try? await Task.sleep(for: CopyFeedback.displayDuration)
            copyFeedback = nil
        }
    }

    @ViewBuilder
    private var title: some View {
        if isRenaming {
            TextField(automaticTitle, text: $draftName)
                .textFieldStyle(.plain)
                .cmuxFont(size: 20, weight: .semibold)
                .foregroundStyle(Color.traceText)
                .focused($isNameFocused)
                .onSubmit {
                    actions.rename(draftName)
                    isRenaming = false
                }
                .onExitCommand { isRenaming = false }
                .help(String(localized: "trace.session.renameHelp", defaultValue: "Name this session. Leave empty to use its own title.", bundle: .module))
        } else {
            Text(customName ?? automaticTitle)
                .cmuxFont(size: 20, weight: .semibold)
                .foregroundStyle(Color.traceText)
                .lineLimit(1)
                .truncationMode(.tail)
                .onTapGesture(count: 2, perform: startRenaming)
                .help(String(localized: "trace.dashboard.renameByDoubleClick", defaultValue: "Double-click to rename", bundle: .module))
        }
    }

    private var moreMenu: some View {
        Menu {
            Button(String(localized: "trace.session.rename", defaultValue: "Rename", bundle: .module), systemImage: "pencil", action: startRenaming)
            Button(
                isPinned
                    ? String(localized: "trace.history.unpin", defaultValue: "Unpin", bundle: .module)
                    : String(localized: "trace.history.pin", defaultValue: "Pin", bundle: .module),
                systemImage: isPinned ? "star.slash" : "star",
                action: actions.togglePin
            )
            Divider()
            Button(String(localized: "trace.history.copyChat", defaultValue: "Copy chat", bundle: .module), systemImage: "doc.on.doc") {
                Task { copyFeedback = await actions.copyChat() ? .copied : .nothingToCopy }
            }
            Button(String(localized: "trace.dashboard.copySessionID", defaultValue: "Copy session ID", bundle: .module), systemImage: "number") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(summary.id.nativeID, forType: .string)
                copyFeedback = .copied
            }
            Button(String(localized: "trace.history.revealTranscript", defaultValue: "Show transcript in Finder", bundle: .module), systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: summary.transcriptPath)])
            }
        } label: {
            Image(systemName: "ellipsis")
                .cmuxFont(size: 12, weight: .semibold)
                .foregroundStyle(Color.traceText)
                .frame(width: TraceMetrics.controlHeight, height: TraceMetrics.controlHeight)
                .background(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous).fill(Color.traceControl))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(String(localized: "trace.dashboard.more", defaultValue: "More", bundle: .module))
        .accessibilityLabel(String(localized: "trace.dashboard.more", defaultValue: "More", bundle: .module))
    }

    private func startRenaming() {
        draftName = customName ?? ""
        isRenaming = true
        isNameFocused = true
    }

    private var automaticTitle: String {
        summary.automaticTitle ?? summary.firstPrompt ?? String.localizedStringWithFormat(
            String(localized: "trace.history.untitled", defaultValue: "Session %@", bundle: .module),
            String(summary.id.nativeID.prefix(8))
        )
    }
}
