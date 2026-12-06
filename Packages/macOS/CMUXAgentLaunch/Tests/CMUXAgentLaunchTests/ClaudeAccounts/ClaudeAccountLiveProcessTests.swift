import CMUXAgentLaunch
import Foundation
import Testing

/// 14 Nov 2026, 17:22: session 15b6e278 ran on account 4 (pid 35764) while its hook record
/// still named pid 92540 on account 2, so account 2 was marked out for account 4's limit and
/// the wake refused the pane. The process table tells which process really runs a session.
@Suite("ClaudeAccountLiveProcess")
struct ClaudeAccountLiveProcessTests {
    /// A `KERN_PROCARGS2` block as the kernel lays it out.
    static func block(arguments: [String], environment: [String]) -> [UInt8] {
        var bytes: [UInt8] = [UInt8(arguments.count), 0, 0, 0]
        bytes += Array("/Users/u/.local/bin/claude".utf8) + [0, 0, 0, 0]
        for word in arguments + environment { bytes += Array(word.utf8) + [0] }
        return bytes + [0]
    }

    @Test("The argument block gives the arguments and only the account and pane variables")
    func parsesBlock() throws {
        let bytes = Self.block(
            arguments: ["/Users/u/.local/bin/claude", "--settings", "/x.json", "--resume", "15b6e278"],
            environment: ["PATH=/usr/bin", "CMUX_SOCKET_CAPABILITY=secret", "CLAUDE_SECURESTORAGE_CONFIG_DIR=/a/4", "CMUX_SURFACE_ID=5C9CB234"]
        )
        let parsed = try #require(ClaudeAccountProcessIdentity.parse(processArguments: bytes))
        #expect(parsed.arguments.last == "15b6e278")
        #expect(parsed.environment == ["CLAUDE_SECURESTORAGE_CONFIG_DIR": "/a/4", "CMUX_SURFACE_ID": "5C9CB234"])
        #expect(ClaudeAccountProcessIdentity.parse(processArguments: [1, 0]) == nil)
    }

    @Test("Only a claude command line names a resumed session")
    func resumedSession() {
        #expect(ClaudeAccountProcessIdentity.resumedSession(arguments: ["/b/claude", "--resume", "S"]) == "S")
        #expect(ClaudeAccountProcessIdentity.resumedSession(arguments: ["claude", "--resume=S", "hello"]) == "S")
        #expect(ClaudeAccountProcessIdentity.resumedSession(arguments: ["/bin/zsh", "-c", "claude --resume S"]) == nil)
        #expect(ClaudeAccountProcessIdentity.resumedSession(arguments: ["/b/claude", "--print"]) == nil)
    }

    @Test("The live case: the process table names pid 35764 on account 4 in the session's pane")
    func liveCase() throws {
        let table: [Int32: (arguments: [String], environment: [String: String])] = [
            // The replaced process, still ending, and the one that replaced it.
            92_540: (["/b/claude", "--resume", "15b6e278"], ["CLAUDE_SECURESTORAGE_CONFIG_DIR": "/a/2", "CMUX_SURFACE_ID": "5C9CB234"]),
            35_764: (["/b/claude", "--resume", "15b6e278"], ["CLAUDE_SECURESTORAGE_CONFIG_DIR": "/a/4", "CMUX_SURFACE_ID": "5C9CB234"]),
            777: (["/bin/zsh"], [:]),
        ]
        let started: [Int32: Int64] = [92_540: 1_794_666_563, 35_764: 1_794_675_797, 777: 5]
        let found = ClaudeAccountProcessIdentity.liveClaudeProcesses(pids: [92_540, 35_764, 777, 1], read: { table[$0] }, startSeconds: { started[$0] })
        let live = try #require(found["15b6e278"])
        #expect(found.count == 1)
        #expect(live.pid == 35_764 && live.environment["CLAUDE_SECURESTORAGE_CONFIG_DIR"] == "/a/4")
        // The pane check: the same session resumed by hand in another pane is not this pane's.
        #expect(live.isIn(surfaceID: "5c9cb234") && !live.isIn(surfaceID: "OTHER"))
    }
}
