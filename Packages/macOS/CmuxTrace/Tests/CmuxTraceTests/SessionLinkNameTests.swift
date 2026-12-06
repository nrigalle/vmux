import Foundation
import Testing
@testable import CmuxTrace

@Suite("Session link names")
struct SessionLinkNameTests {
    @Test func usableNamesHaveLettersDigitsSpacesAndAFewMarks() {
        for name in ["Lead", "Engineer 2", "Atlas RC: Five-terminal", "review_team.v2", "Ingénieur", "  Lead  "] {
            #expect(SessionLinkName.problem(in: name) == nil, "\(name)")
        }
    }

    @Test func eachProblemIsNamed() {
        #expect(SessionLinkName.problem(in: "  ") == .empty)
        #expect(SessionLinkName.problem(in: String(repeating: "x", count: 41)) == .tooLong)
        #expect(SessionLinkName.problem(in: "All") == .reserved)
        #expect(SessionLinkName.problem(in: "cmux") == .reserved)
        // "From your user #<id>:" marks the person's own messages and "From cmux #<id>:" the app's
        // notices: no member may type as either, whatever its case or spacing.
        for name in ["your user", "Your  User", " YOUR USER ", "CMUX"] {
            #expect(SessionLinkName.problem(in: name) == .reserved, "\(name)")
        }
        #expect(SessionLinkName.problem(in: "your users") == nil)
        #expect(SessionLinkName.problem(in: "-rf") == .leadingHyphen)
        // Characters that would break out of a quoted shell argument, or read as a target.
        for (name, bad) in [("Na\"me", "\""), ("a$(b)", "$"), ("tick`s", "`"), ("back\\slash", "\\"), ("@owner", "@"), ("two\nlines", "\n")] as [(String, Character)] {
            #expect(SessionLinkName.problem(in: name) == .unsupportedCharacter(bad), "\(name)")
        }
    }

    @Test func anyTitleBecomesAUsableName() {
        #expect(SessionLinkName.cleaned("Fix \"cache\" $(now)!") == "Fix cache now")
        #expect(SessionLinkName.cleaned("--dangerous flag") == "dangerous flag")
        #expect(SessionLinkName.cleaned("all") == "Session")
        #expect(SessionLinkName.cleaned("Your User") == "Session")
        #expect(SessionLinkName.cleaned("✳ ⠂") == "Session")
        #expect(SessionLinkName.cleaned("Investigate the five terminal transistor convergence regression", limit: 36) == "Investigate the five terminal")
        #expect(SessionLinkName.cleaned(String(repeating: "x", count: 60), limit: 10) == String(repeating: "x", count: 10))
        for title in ["Fix \"cache\" $(now)!", "--dangerous flag", "a`b`c", "Atlas RC: Five-terminal transistors"] {
            #expect(SessionLinkName.problem(in: SessionLinkName.cleaned(title)) == nil, "\(title)")
        }
    }
}
