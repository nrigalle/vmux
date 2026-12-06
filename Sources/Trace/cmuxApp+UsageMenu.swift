import SwiftUI

extension cmuxApp {
    /// The "Usage" menu of the menu bar: the cost card, then the daily budget.
    ///
    /// The first row is a stand-in: `CmuxUsageMenu` gives it the card as its view when the
    /// person opens the menu bar. The fork's Usage menu takes the place of the History menu,
    /// whose commands keep their shortcuts (the app routes them itself).
    @CommandsBuilder
    var usageCommands: some Commands {
        CommandMenu(CmuxUsageMenu.title) {
            Button(CmuxUsageMenu.cardRowTitle) {}
                .disabled(true)
            Divider()
            Button(String(localized: "trace.usage.dailyBudget", defaultValue: "Daily Budget…")) {
                CmuxTraceRuntime.current.openDailyBudgetSheet()
            }
        }
    }
}
