import Foundation
import Testing
@testable import CmuxTrace

@Suite("Codex thread starter")
struct CodexThreadStarterTests {
    private let threadID = "019f8009-e41e-7d60-b66a-26d4ce1899e4"

    /// A stand-in app server: answers each request line in order and logs what it received.
    private func fakeServer(in directory: TestDirectory, threadLine: String) throws -> URL {
        let log = directory.url.appendingPathComponent("requests.log").path
        let script = """
        #!/bin/sh
        read -r line; printf '%s\\n' "$line" >> '\(log)'
        printf '%s\\n' '{"id":1,"result":{}}'
        read -r line; printf '%s\\n' "$line" >> '\(log)'
        read -r line; printf '%s\\n' "$line" >> '\(log)'
        printf '%s\\n' '{"method":"thread/started","params":{}}'
        printf '%s\\n' '\(threadLine)'
        read -r line; printf '%s\\n' "$line" >> '\(log)'
        printf '%s\\n' '{"id":3,"result":{}}'
        sleep 5
        """
        let url = directory.url.appendingPathComponent("codex")
        try Data(script.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    private func options(_ directory: TestDirectory, mode: ClaudePermissionMode) -> CodexThreadStarter.Options {
        CodexThreadStarter.Options(workingDirectory: directory.url.path, model: "gpt-6-astra", effort: "xhigh", permissionMode: mode, name: "Reviewer")
    }

    private func requests(in directory: TestDirectory) throws -> [[String: Any]] {
        try String(contentsOf: directory.url.appendingPathComponent("requests.log"), encoding: .utf8)
            .split(separator: "\n")
            .compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }

    @Test func theSessionIsCreatedNamedAndItsIDReturned() async throws {
        let directory = try TestDirectory()
        let server = try fakeServer(in: directory, threadLine: #"{"id":2,"result":{"thread":{"id":"\#(threadID)","sessionId":"\#(threadID)","path":"/sessions/rollout-\#(threadID).jsonl"}}}"#)
        let thread = try await CodexThreadStarter(executable: server, environment: [:]).start(options(directory, mode: .bypassPermissions))
        #expect(thread == CodexThreadStarter.Thread(id: threadID, rolloutPath: "/sessions/rollout-\(threadID).jsonl"))

        let requests = try requests(in: directory)
        #expect(requests.map { $0["method"] as? String } == ["initialize", "initialized", "thread/start", "thread/name/set"])
        let start = try #require(requests[2]["params"] as? [String: Any])
        #expect(start["model"] as? String == "gpt-6-astra")
        #expect(start["approvalPolicy"] as? String == "never")
        #expect(start["sandbox"] as? String == "danger-full-access")
        #expect((start["config"] as? [String: Any])?["model_reasoning_effort"] as? String == "xhigh")
        #expect((requests[3]["params"] as? [String: Any])?["name"] as? String == "Reviewer")
    }

    @Test func aThreadWhoseIDsDisagreeIsRefused() async throws {
        let directory = try TestDirectory()
        let server = try fakeServer(in: directory, threadLine: #"{"id":2,"result":{"thread":{"id":"\#(threadID)","sessionId":"other"}}}"#)
        await #expect(throws: CodexThreadStarter.Failure.invalidSession) {
            _ = try await CodexThreadStarter(executable: server, environment: [:]).start(options(directory, mode: .default))
        }
    }

    @Test func aReadOnlySessionNeverAsksAndCannotWrite() async throws {
        let directory = try TestDirectory()
        let server = try fakeServer(in: directory, threadLine: #"{"id":2,"result":{"thread":{"id":"\#(threadID)","sessionId":"\#(threadID)"}}}"#)
        let thread = try await CodexThreadStarter(executable: server, environment: [:]).start(options(directory, mode: .plan))
        #expect(thread.rolloutPath == nil)
        let start = try #require(try requests(in: directory)[2]["params"] as? [String: Any])
        #expect(start["approvalPolicy"] as? String == "never")
        #expect(start["sandbox"] as? String == "read-only")
    }

    @Test func aServerErrorIsReportedWithItsMessage() async throws {
        let directory = try TestDirectory()
        let server = try fakeServer(in: directory, threadLine: #"{"id":2,"error":{"message":"model not allowed"}}"#)
        do {
            _ = try await CodexThreadStarter(executable: server, environment: [:]).start(options(directory, mode: .default))
            Issue.record("expected a failure")
        } catch let failure as CodexThreadStarter.Failure {
            #expect(failure == .refused("model not allowed"))
        }
    }
}
