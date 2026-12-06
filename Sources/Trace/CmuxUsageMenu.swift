import AppKit
import CmuxTrace
import CmuxTraceUI
import SwiftUI

/// Draws the card of the "Usage" menu: what today, the last 30 days and everything on this Mac
/// would cost at API prices, split between Claude and Codex, against the daily budget.
///
/// The menu itself is one of the app's SwiftUI command menus (`usageCommands`), so the bar is
/// SwiftUI's from end to end: an item added to the bar from AppKit is dropped whenever SwiftUI
/// syncs it, which closed that menu as it opened. A SwiftUI menu row cannot hold a custom view,
/// so this object hands the card to the menu's first row as its view. The row, its menu and the
/// menu's delegate stay SwiftUI's own: a proxy passes every delegate call on, then puts the
/// card back in case SwiftUI made the rows anew.
@MainActor
final class CmuxUsageMenu: NSObject {
    /// The menu's title in the bar; the command menu and the lookup below share it.
    static var title: String { String(localized: "trace.usage.menu", defaultValue: "Usage") }
    /// Title of the row the card covers. Seen only if the card could not be attached.
    static var cardRowTitle: String { String(localized: "trace.usage.cardRow", defaultValue: "Estimated cost at API prices") }
    private static let cardRowIdentifier = NSUserInterfaceItemIdentifier("cmuxTrace.usageCard")

    /// One view for the app's life: it follows the models it reads, also while the menu is open.
    private let host: NSHostingView<CmuxUsageMenuCard>
    private let proxy = CmuxMenuDelegateProxy()
    private var observers: [any NSObjectProtocol] = []
    /// How many times the card had to be given to a row: once, unless SwiftUI remade the rows.
    private(set) var attachCount = 0

    /// - Parameters:
    ///   - sessions: The priced sessions.
    ///   - settings: Where the daily budget is kept.
    init(sessions: TraceSessionsModel, settings: TraceSettings) {
        host = NSHostingView(rootView: CmuxUsageMenuCard(sessions: sessions, settings: settings))
        super.init()
        proxy.afterRefresh = { [weak self] menu in self?.attachCard(in: menu) }
    }

    /// Attaches the card now and each time the person opens the menu bar, before any menu shows.
    func start() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        // Posted on the main thread for every menu that starts tracking: only the bar matters,
        // whichever of its menus the notification names.
        observers.append(center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { [weak self] notification in
            guard var root = notification.object as? NSMenu else { return }
            while let supermenu = root.supermenu { root = supermenu }
            let tracked = ObjectIdentifier(root)
            MainActor.assumeIsolated {
                guard let self, NSApp.mainMenu.map(ObjectIdentifier.init) == tracked else { return }
                self.attach()
            }
        })
        observers.append(center.addObserver(forName: NSApplication.didFinishLaunchingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.attach() }
        })
        attach()
    }

    /// The Usage menu of the bar, nil until SwiftUI has built it.
    private var menu: NSMenu? {
        NSApp.mainMenu?.items.first { $0.title == Self.title }?.submenu
    }

    /// Stands the proxy in front of the menu's delegate and puts the card in its row. SwiftUI
    /// gives the menu its own delegate back whenever it syncs the bar, so this runs at each open.
    private func attach() {
        guard let menu else { return }
        if menu.delegate !== proxy {
            proxy.forwarded = menu.delegate
            menu.delegate = proxy
        }
        attachCard(in: menu)
    }

    private func attachCard(in menu: NSMenu) {
        let row = menu.items.first { $0.identifier == Self.cardRowIdentifier }
            ?? menu.items.first { $0.title == Self.cardRowTitle }
        guard let row else { return }
        row.identifier = Self.cardRowIdentifier
        // The card's height follows its content (the budget line comes and goes).
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        if row.view !== host {
            row.view = host
            attachCount += 1
        }
    }

#if DEBUG
    /// The card sized to its content, for the lab's snapshots.
    var cardView: NSView {
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        return host
    }

    /// What the lab's checks read: whether the card sits in the menu's row and is on screen, who
    /// the menu reports to, and which delegate calls SwiftUI's own object answers.
    var debugState: [String: String] {
        let forwarded = proxy.forwarded
        let calls = [
            "menuNeedsUpdate:", "numberOfItemsInMenu:", "menu:updateItem:atIndex:shouldCancel:", "menuWillOpen:",
            "menuDidClose:", "menu:willHighlightItem:", "menuHasKeyEquivalent:forEvent:target:action:",
        ]
        return [
            "card_in_row": String(host.enclosingMenuItem != nil),
            "card_on_screen": String(host.window != nil),
            "attach_count": String(attachCount),
            "delegate": menu?.delegate.map { String(describing: type(of: $0)) } ?? "none",
            "forwarded": forwarded.map { String(describing: type(of: $0)) } ?? "none",
            "forwarded_answers": calls.filter { forwarded?.responds(to: NSSelectorFromString($0)) == true }.joined(separator: " "),
            "refreshes": String(proxy.refreshCount),
        ]
    }
#endif
}

/// Sits in front of a menu's delegate without taking its place: every delegate call the menu
/// makes reaches the delegate that was there, and `afterRefresh` runs once that delegate has
/// refreshed the menu's rows, just before they show.
@MainActor
final class CmuxMenuDelegateProxy: NSObject, NSMenuDelegate {
    /// The delegate the menu had; calls go on to it. The Objective-C runtime's lookups below
    /// are not isolated, hence the marker; it is only ever touched on the main thread.
    nonisolated(unsafe) weak var forwarded: (any NSMenuDelegate)?
    /// Runs after `forwarded` refreshed the rows of a menu about to show.
    var afterRefresh: (@MainActor (NSMenu) -> Void)?
    /// How many times a menu was refreshed through this proxy.
    private(set) var refreshCount = 0

    func menuNeedsUpdate(_ menu: NSMenu) {
        forwarded?.menuNeedsUpdate?(menu)
        refreshCount += 1
        afterRefresh?(menu)
    }

    /// The last call before the rows show, also for a delegate that fills its menu row by row
    /// (`numberOfItems(in:)`), where `menuNeedsUpdate` is never sent.
    func menuWillOpen(_ menu: NSMenu) {
        forwarded?.menuWillOpen?(menu)
        afterRefresh?(menu)
    }

    // Everything else the menu may ask goes to the delegate that was there.
    override nonisolated func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || forwarded?.responds(to: selector) == true
    }

    override nonisolated func forwardingTarget(for selector: Selector!) -> Any? {
        if let forwarded, forwarded.responds(to: selector) { return forwarded }
        return super.forwardingTarget(for: selector)
    }
}

/// The card of the Usage menu, kept current by the models it reads.
struct CmuxUsageMenuCard: View {
    let sessions: TraceSessionsModel
    let settings: TraceSettings

    var body: some View {
        UsageMenuCard(
            summary: UsageSummary(snapshot: sessions.snapshot, today: sessions.today),
            dailyBudget: settings.dailyBudgetUSD,
            isComplete: sessions.snapshot.isComplete
        )
    }
}
