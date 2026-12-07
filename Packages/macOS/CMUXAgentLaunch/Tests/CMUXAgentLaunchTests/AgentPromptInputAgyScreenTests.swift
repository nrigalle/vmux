import CMUXAgentLaunch
import Foundation
import Testing

/// Team unit 8: the nudge reads an agy pane's prompt box before it types (never over a draft).
/// The screens are the foot of real agy 1.5.24 screens the AGY-SEAT seat saved on 6 Dec 2026
/// (vmux-team tests/agy-screens), the long rules shortened; they read as plain text, so no span
/// is faint. Only APIs that existed before unit 8 are used: on the base these fail by assertion.
@Suite("AgentPromptInputAgyScreens")
struct AgentPromptInputAgyScreenTests {
    static let rule = String(repeating: "\u{2500}", count: 40)
    static let status = "auto \u{00B7} Gemini 4 Neon \u{00B7} low"

    /// One plain span per line, as the render grid gives a screen with no faint text.
    static func rows(_ lines: [String]) -> [[AgentPromptScreenSpan]] {
        lines.map { [AgentPromptScreenSpan(column: 0, text: $0, faint: false)] }
    }

    static func state(_ lines: [String]) -> AgentPromptInputState {
        AgentPromptInputState(screenRows: rows(lines))
    }

    @Test("A busy agy pane reads empty: its esc to cancel footer is no dialog (busy.txt)")
    func busyIsNoDialog() {
        let screen = ["> Reply with the single word OK and nothing else. [m0a9e01]", "\u{28F7}  Generating...", Self.rule, ">", Self.rule,
                      "esc to cancel                                  " + Self.status]
        #expect(Self.state(screen) == .empty)
    }

    @Test("A draft in agy's composer is a draft, so nothing is typed over it (draft.txt)")
    func draftIsDraft() {
        let screen = [" \u{2503} Press Shift+Tab to switch agent modes, or change Agent Mode in /config.", " \u{2503} esc to dismiss",
                      Self.rule, "> draft words here", Self.rule, "                                               " + Self.status]
        #expect(Self.state(screen) == .draft("draft words here"))
    }

    @Test("A draft that wraps over two rows is read whole")
    func wrappedDraft() {
        let screen = ["OK", Self.rule, "> first row of a long draft", "  second row", Self.rule, "   " + Self.status]
        #expect(Self.state(screen) == .draft("first row of a long draft\n  second row"))
    }

    @Test("Empty agy composers read empty: after a draft, after a turn, at first start (3 screens)")
    func emptyComposers() {
        let shortcuts = "? for shortcuts                                " + Self.status
        let afterDraft = [" \u{2503} esc to dismiss", Self.rule, ">                 ", Self.rule, shortcuts]
        let afterTurn = ["  OK", "", Self.rule, ">", Self.rule, shortcuts]
        let start = [" \u{2503} esc to dismiss", Self.rule, "> Auto mode: edits & safe commands auto-approved (shift+tab to cycle)", Self.rule, shortcuts]
        #expect(Self.state(afterDraft) == .empty)
        #expect(Self.state(afterTurn) == .empty)
        #expect(Self.state(start) == .empty)
    }

    @Test("The first-start hint is a draft once the footer no longer offers shortcuts")
    func hintWithoutShortcutsIsDraft() {
        let screen = [Self.rule, "> Auto mode: edits & safe commands auto-approved (shift+tab to cycle)", Self.rule, "   " + Self.status]
        #expect(Self.state(screen) == .draft("Auto mode: edits & safe commands auto-approved (shift+tab to cycle)"))
    }

    @Test("A screen ending with a rule but no agy footer is not read as agy's composer")
    func notAgyWithoutFooter() {
        let screen = [Self.rule, "> quoted text in some output", Self.rule, "a shell prompt $"]
        #expect(Self.state(screen) == .unknown)
    }

    @Test("Codex and Claude prompts read as before")
    func otherAgentsUnchanged() {
        #expect(Self.state(["\u{203A} hello", "", "  ? for shortcuts"]) == .draft("hello"))
        #expect(Self.state([Self.rule, "\u{276F}\u{00A0}", Self.rule]) == .empty)
    }

    @Test("agy's process (its launcher execs the real binary, named antigravity) is an agent")
    func agyProcessIsAgent() {
        let real = ["/opt/homebrew/Caskroom/antigravity-cli/1.5.24,5270640559783936/antigravity", "--model", "gemini-4-neon-low"]
        #expect(ForegroundAgentScan.agentKind(arguments: real)?.rawValue == "agy")
        #expect(ForegroundAgentScan.agentKind(arguments: ["/bin/bash", "/Applications/Vmux.app/Contents/Resources/bin/agy", "-i", "x"])?.rawValue == "agy")
        #expect(ForegroundAgentScan.agentKind(arguments: ["/bin/zsh", "-l"]) == nil)
    }
}
