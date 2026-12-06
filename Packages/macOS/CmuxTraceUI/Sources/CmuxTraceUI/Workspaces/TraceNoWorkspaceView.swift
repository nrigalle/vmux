import CmuxFoundation
public import SwiftUI

/// The main area when the window has no workspace: what a workspace is, and how to add one.
///
/// Transparent: the app draws it over its own terminal background.
public struct TraceNoWorkspaceView: View {
    private let addWorkspace: () -> Void
    private let openTerminal: () -> Void

    /// Creates the view.
    /// - Parameters:
    ///   - addWorkspace: Opens the New workspace sheet.
    ///   - openTerminal: Opens a plain shell in the home folder.
    public init(addWorkspace: @escaping () -> Void, openTerminal: @escaping () -> Void) {
        self.addWorkspace = addWorkspace
        self.openTerminal = openTerminal
    }

    public var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "folder.badge.plus")
                .cmuxFont(size: 24)
                .foregroundStyle(Color.traceTertiary)
                .frame(width: 56, height: 56)
                .background(RoundedRectangle(cornerRadius: TraceMetrics.surfaceRadius, style: .continuous).fill(Color.traceControl))
                .padding(.bottom, 16)
            Text(String(localized: "trace.noWorkspace.title", defaultValue: "No workspace", bundle: .module))
                .cmuxFont(size: 17, weight: .semibold)
                .foregroundStyle(Color.traceText)
            Text(String(localized: "trace.noWorkspace.message", defaultValue: "A workspace is a folder you work in. Its sessions open here, side by side.", bundle: .module))
                .cmuxFont(size: 13)
                .foregroundStyle(Color.traceSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
                .padding(.top, 6)
            HStack(spacing: 8) {
                Button(String(localized: "trace.noWorkspace.terminal", defaultValue: "Open a terminal", bundle: .module), action: openTerminal)
                    .buttonStyle(TraceButtonStyle(kind: .secondary))
                Button(String(localized: "trace.addWorkspace.title", defaultValue: "New workspace", bundle: .module), action: addWorkspace)
                    .buttonStyle(TraceButtonStyle(kind: .primary))
            }
            .padding(.top, 20)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .cmuxFontMagnificationEnvironment()
    }
}
