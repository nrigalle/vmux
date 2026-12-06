import CmuxFoundation
public import SwiftUI

/// The main area of a workspace without sessions: its name and folder, and the ways to start one.
///
/// Transparent: the app draws it over its own terminal background.
public struct TraceEmptyWorkspaceView: View {
    private let title: String
    private let folder: String
    private let newSession: () -> Void
    private let newTerminal: () -> Void
    private let format = TraceFormat()

    /// Creates the view.
    /// - Parameters:
    ///   - title: Workspace name.
    ///   - folder: Workspace folder, where sessions start.
    ///   - newSession: Opens the New session sheet for this workspace.
    ///   - newTerminal: Opens a plain shell in the folder.
    public init(title: String, folder: String, newSession: @escaping () -> Void, newTerminal: @escaping () -> Void) {
        self.title = title
        self.folder = folder
        self.newSession = newSession
        self.newTerminal = newTerminal
    }

    public var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "terminal")
                .cmuxFont(size: 24, weight: .regular)
                .foregroundStyle(Color.traceTertiary)
                .frame(width: 56, height: 56)
                .background(
                    RoundedRectangle(cornerRadius: TraceMetrics.surfaceRadius, style: .continuous)
                        .fill(Color.traceControl)
                )
                .padding(.bottom, 16)
            Text(title)
                .cmuxFont(size: 17, weight: .semibold)
                .foregroundStyle(Color.traceText)
                .lineLimit(1)
            Text(format.abbreviatedPath(folder))
                .cmuxFont(size: 12)
                .foregroundStyle(Color.traceSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.top, 4)
            Text(String(localized: "trace.emptyWorkspace.message", defaultValue: "No sessions yet.", bundle: .module))
                .cmuxFont(size: 13)
                .foregroundStyle(Color.traceTertiary)
                .padding(.top, 12)
            HStack(spacing: 8) {
                Button(String(localized: "trace.emptyWorkspace.terminal", defaultValue: "Terminal", bundle: .module), action: newTerminal)
                    .buttonStyle(TraceButtonStyle(kind: .secondary))
                Button(String(localized: "trace.newSession.title", defaultValue: "New session", bundle: .module), action: newSession)
                    .buttonStyle(TraceButtonStyle(kind: .primary))
            }
            .padding(.top, 20)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .cmuxFontMagnificationEnvironment()
    }
}
