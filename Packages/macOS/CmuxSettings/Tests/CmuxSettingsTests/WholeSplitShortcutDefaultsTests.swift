import Testing
@testable import CmuxSettings

/// New Column and New Row take the browser splits' former strokes (item 32),
/// unless the person bound a browser split to that stroke on purpose.
@Suite struct WholeSplitShortcutDefaultsTests {
    private let commandOptionD = StoredShortcut(first: ShortcutStroke(key: "d", command: true, option: true))
    private let commandShiftOptionD = StoredShortcut(
        first: ShortcutStroke(key: "d", command: true, shift: true, option: true)
    )

    /// Resolves `action` the way Settings and the runtime do, with `explicit`
    /// as the only bindings the person saved.
    private func effective(
        _ action: ShortcutAction,
        explicit: [ShortcutAction: StoredShortcut] = [:]
    ) -> StoredShortcut? {
        action.effectivePersistedShortcutResolvingLegacyConflicts(
            explicit[action],
            explicitlyConfiguredShortcut: { explicit[$0] },
            bindingsConflict: { proposed, _, configured in proposed == configured }
        )
    }

    @Test func newColumnAndNewRowOwnTheFormerBrowserSplitStrokes() {
        #expect(effective(.newColumn) == commandOptionD)
        #expect(effective(.newRow) == commandShiftOptionD)
        #expect(effective(.newColumnLeft) == nil)
        #expect(effective(.newRowUp) == nil)
        #expect(effective(.splitBrowserRight) == nil)
        #expect(effective(.splitBrowserDown) == nil)
    }

    @Test func aBrowserSplitBoundOnPurposeKeepsItsStroke() {
        let explicit: [ShortcutAction: StoredShortcut] = [
            .splitBrowserRight: commandOptionD,
            .splitBrowserDown: commandShiftOptionD,
        ]
        #expect(effective(.splitBrowserRight, explicit: explicit) == commandOptionD)
        #expect(effective(.newColumn, explicit: explicit) == nil)
        #expect(effective(.newRow, explicit: explicit) == nil)
    }

    @Test func anUnboundOrDifferentBrowserSplitLeavesTheNewDefaults() {
        let explicit: [ShortcutAction: StoredShortcut] = [
            .splitBrowserRight: .unbound,
            .splitBrowserDown: StoredShortcut(first: ShortcutStroke(key: "b", command: true, option: true)),
        ]
        #expect(effective(.newColumn, explicit: explicit) == commandOptionD)
        #expect(effective(.newRow, explicit: explicit) == commandShiftOptionD)
    }

    @Test func anExplicitNewColumnBindingWins() {
        let custom = StoredShortcut(first: ShortcutStroke(key: "k", command: true, option: true))
        let explicit: [ShortcutAction: StoredShortcut] = [
            .newColumn: custom,
            .splitBrowserRight: commandOptionD,
        ]
        #expect(effective(.newColumn, explicit: explicit) == custom)
    }
}
