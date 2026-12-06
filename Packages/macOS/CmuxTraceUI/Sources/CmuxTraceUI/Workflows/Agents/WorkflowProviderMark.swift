import AppKit
import CmuxFoundation
import CmuxTrace
import SwiftUI

/// A provider's official mark at 14 pt: Claude's spark, OpenAI's blossom, from the app's agent
/// icons (the same images its tabs show). Never alone: the provider's name sits next to it.
/// Outside the app, where those images do not exist, a plain glyph stands in.
struct WorkflowProviderMark: View {
    let provider: SessionProvider
    /// Side of the mark, in points.
    var size: CGFloat = 14

    var body: some View {
        Group {
            if Self.providersWithMark.contains(provider) {
                // Asked by name, so the light or the dark drawing is chosen with the color scheme,
                // each time it changes. An `NSImage` handed to SwiftUI keeps the drawing of the
                // moment it was loaded: OpenAI's white blossom stayed white in a light app.
                Image(Self.assetName(for: provider), bundle: .main)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: provider == .claude ? "asterisk" : "hexagon")
                    .cmuxFont(size: 11, weight: .semibold)
                    .foregroundStyle(Color.traceSecondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// The name of a provider's mark among the app's agent icons.
    static func assetName(for provider: SessionProvider) -> String {
        switch provider {
        case .claude: "AgentIcons/Claude"
        case .codex: "AgentIcons/Codex"
        }
    }

    /// The providers whose mark the app holds, looked up once; none in previews and tests.
    @MainActor private static let providersWithMark = Set(
        SessionProvider.allCases.filter { NSImage(named: assetName(for: $0)) != nil }
    )
}
