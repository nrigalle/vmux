import AppKit
import Foundation

extension AppDelegate {
    func isRunningUnderXCTest(_ env: [String: String]) -> Bool {
        // The CI wrapper uses xcodebuild's TEST_RUNNER_ forwarding so its marker
        // exists before XCTest connects. Standard XCTest keys cover other paths.
        MacSentryStartupPolicy.isRunningUnderXCTest(environment: env)
    }

    /// A test run asked to stay off the screen and never take the person's focus: a Debug build
    /// under XCTest with `CMUX_HEADLESS_TESTS=1`, set only by a local test run
    /// (TEST_RUNNER_CMUX_HEADLESS_TESTS). Read once. Always false in a Release build and in the
    /// app the person runs.
    var isRunningHeadlessTests: Bool { Self.isHeadlessTestRun }

#if DEBUG
    private static let isHeadlessTestRun: Bool = {
        let env = ProcessInfo.processInfo.environment
        return MacSentryStartupPolicy.isRunningUnderXCTest(environment: env) && env["CMUX_HEADLESS_TESTS"] == "1"
    }()
#else
    private static let isHeadlessTestRun = false
#endif

    /// In a headless test run, every window the app or a test puts on screen is made fully
    /// transparent and lets clicks pass through it: nothing shows and nothing is in the person's
    /// way, while the window still exists, orders and takes the keyboard as in any test run.
    /// Nothing happens in any other run, nor in a Release build.
    func installHeadlessWindowsIfNeeded() {
#if DEBUG
        guard isRunningHeadlessTests else { return }
        _ = Self.didInstallHeadlessWindows
        for window in NSApp.windows { window.cmux_hideForHeadlessTests() }
#endif
    }

#if DEBUG
    private static let didInstallHeadlessWindows: Void = {
        let swaps: [(Selector, Selector)] = [
            (#selector(NSWindow.order(_:relativeTo:)), #selector(NSWindow.cmux_headlessOrder(_:relativeTo:))),
            (#selector(NSWindow.orderFrontRegardless), #selector(NSWindow.cmux_headlessOrderFrontRegardless)),
            (#selector(setter: NSWindow.alphaValue), #selector(NSWindow.cmux_headlessSetAlphaValue(_:))),
        ]
        for (original, replacement) in swaps {
            guard let originalMethod = class_getInstanceMethod(NSWindow.self, original),
                  let replacementMethod = class_getInstanceMethod(NSWindow.self, replacement) else { continue }
            method_exchangeImplementations(originalMethod, replacementMethod)
        }
    }()
#endif
}

#if DEBUG
/// The headless test run's window methods (see ``AppDelegate/installHeadlessWindowsIfNeeded()``):
/// each calls the original, exchanged in, after keeping the window invisible.
extension NSWindow {
    @objc func cmux_headlessOrder(_ place: NSWindow.OrderingMode, relativeTo otherWindow: Int) {
        cmux_hideForHeadlessTests()
        cmux_headlessOrder(place, relativeTo: otherWindow)
    }

    @objc func cmux_headlessOrderFrontRegardless() {
        cmux_hideForHeadlessTests()
        cmux_headlessOrderFrontRegardless()
    }

    @objc func cmux_headlessSetAlphaValue(_ value: CGFloat) {
        cmux_headlessSetAlphaValue(0)
    }

    func cmux_hideForHeadlessTests() {
        alphaValue = 0
        ignoresMouseEvents = true
    }
}
#endif
