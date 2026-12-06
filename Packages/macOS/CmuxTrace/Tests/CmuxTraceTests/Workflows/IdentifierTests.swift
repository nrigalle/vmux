import Testing
@testable import CmuxTrace

@Suite("Identifiers")
struct IdentifierTests {
    @Test(arguments: ["CON", "con", "CON.json", "PRN.trace", "AUX", "NUL.data", "COM1", "com9.rollout", "LPT1", "lpt9.backup"])
    func windowsDeviceNamesAreRefused(value: String) {
        #expect(WorkflowStorageKey(value) == nil)
    }

    @Test(arguments: ["workflow.", "release..", "a" + String(repeating: "b", count: 230), "", ".hidden", "folder/name", "folder\\name", "name ", "é"])
    func nonPortableKeysAreRefused(value: String) {
        #expect(WorkflowStorageKey(value) == nil)
    }

    @Test(arguments: ["concurrent", "console", "auxiliary", "com10", "lpt10", "workflow.v2", "a" + String(repeating: "b", count: 229)])
    func portableKeysAreAccepted(value: String) {
        #expect(WorkflowStorageKey(value)?.rawValue == value)
    }

    @Test func workflowIDsSlugTheName() {
        let ids = WorkflowIdentifiers()
        let nowMs = 1_790_000_000_000.0
        let suffix = String(Int64(nowMs), radix: 36)
        #expect(ids.workflowID(name: "Daily release prep", createdAtMs: nowMs) == "daily-release-prep-\(suffix)")
        #expect(ids.workflowID(name: "  --Été 2026!! ", createdAtMs: nowMs) == "t-2026-\(suffix)")
        #expect(ids.workflowID(name: "🚀", createdAtMs: nowMs) == "workflow-\(suffix)")
        #expect(ids.workflowID(name: String(repeating: "ab ", count: 20), createdAtMs: nowMs).hasPrefix("ab-ab-ab-ab-ab-ab-ab-ab-ab-ab-ab-"))
        #expect(WorkflowStorageKey(ids.workflowID(name: "Daily release prep", createdAtMs: nowMs)) != nil)
    }

    @Test func runIDsUseTheUTCSecondAndARandomSuffix() {
        let ids = WorkflowIdentifiers()
        let startedAtMs = 1_790_604_192_345.0
        let id = ids.runID(startedAtMs: startedAtMs, randomFraction: 0.5)
        #expect(id == "2026-09-28_14-03-12_\(String(500_000, radix: 36))")
        #expect(WorkflowStorageKey(id) != nil)
        #expect(ids.runName("  " + String(repeating: "n", count: 130)) == String(repeating: "n", count: 120))
    }
}
