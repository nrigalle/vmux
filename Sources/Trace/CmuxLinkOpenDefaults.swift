import Foundation

/// Makes `open <url>` typed in a terminal follow the app's default for links: the person's own
/// browser.
///
/// The app registers "off" for cmux's built-in browser (``CmuxTraceRuntime``), and registered
/// defaults are seen by the app alone. The `open` script cmux puts in its terminals
/// (`Resources/bin/open`) reads the stored settings from outside, with `defaults read`: where
/// nothing is stored it finds nothing and keeps cmux's own default, the built-in browser. So a
/// link opened from a terminal went to the built-in browser while Settings showed that option
/// off. Storing the one value the script reads first closes the gap; the script stays as it is.
enum CmuxLinkOpenDefaults {
    /// The setting the script reads first. Only when it is absent does the script read the
    /// link-click one, and the other link settings are read by the app alone.
    static let openCommandKey = BrowserLinkOpenSettings.interceptTerminalOpenCommandInCmuxBrowserKey

    /// Stores "off" for the `open` command's setting when the app's own domain stores nothing
    /// for it. Called once when the app opens, after its defaults are registered.
    ///
    /// Side effect: at most one write to the app's preferences. A value already stored, by the
    /// person in Settings or by their settings file, is never touched.
    /// - Parameters:
    ///   - defaults: The app's defaults.
    ///   - domain: The app's own preference domain, the one the script reads; none, nothing is done.
    static func storeIfNoneStored(defaults: UserDefaults = .standard, domain: String? = Bundle.main.bundleIdentifier) {
        guard let domain, shouldStore(given: defaults.persistentDomain(forName: domain) ?? [:]) else { return }
        defaults.set(false, forKey: openCommandKey)
    }

    /// The rule: store only when the domain holds no value at all for the script's first setting.
    /// - Parameter stored: What the app's own domain holds, without the registered defaults.
    static func shouldStore(given stored: [String: Any]) -> Bool {
        stored[openCommandKey] == nil
    }
}
