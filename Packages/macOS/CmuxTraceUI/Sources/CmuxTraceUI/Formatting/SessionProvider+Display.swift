import CmuxTrace
import Foundation

extension SessionProvider {
    /// Product name shown in rows and menus.
    var displayName: String {
        switch self {
        case .claude: return String(localized: "trace.provider.claude", defaultValue: "Claude", bundle: .module)
        case .codex: return String(localized: "trace.provider.codex", defaultValue: "Codex", bundle: .module)
        }
    }
}
