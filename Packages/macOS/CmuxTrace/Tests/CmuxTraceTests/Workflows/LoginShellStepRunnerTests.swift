import Foundation
import Testing
@testable import CmuxTrace

@Suite("Login shell environment")
struct LoginShellStepRunnerTests {
    @Test func textThatTheProfilePrintsIsLeftOut() {
        let output = Data("Welcome back!\n__CMUX_TRACE_ENVIRONMENT__PATH=/opt/homebrew/bin:/usr/bin\0HOME=/Users/me\0EMPTY=\0=broken\0".utf8)
        #expect(LoginShellEnvironment.parse(output) == ["PATH": "/opt/homebrew/bin:/usr/bin", "HOME": "/Users/me", "EMPTY": ""])
        #expect(LoginShellEnvironment.parse(Data("PATH=/usr/bin\0".utf8)) == nil)
    }

    @Test func aShellThatFailsFallsBackToTheAppsEnvironment() async throws {
        let directory = try TestDirectory()
        let shell = directory.url.appendingPathComponent("shell")
        try Data("#!/bin/sh\nexit 3\n".utf8).write(to: shell)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shell.path)
        #expect(await LoginShellEnvironment.environment(of: shell.path) == nil)

        let runner = LoginShellStepRunner(environment: LoginShellEnvironment(shellPath: shell.path, fallback: ["MARKER": "fallback", "PATH": "/usr/bin:/bin"]))
        let result = try await runner.runScript(.sh, code: "printf %s \"$MARKER\"", workingDirectory: directory.url.path, variables: [:]) { _ in }
        #expect(result.standardOutput == "fallback")
    }

    @Test func executablesAreFoundAlongTheResolvedPath() async throws {
        let directory = try TestDirectory()
        let bin = directory.url.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let tool = bin.appendingPathComponent("codex")
        try Data("#!/bin/sh\n".utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        let environment = LoginShellEnvironment(shellPath: "/nonexistent/shell", fallback: ["PATH": "/nonexistent:\(bin.path)"])
        #expect(await environment.executable(named: "codex")?.path == tool.path)
        #expect(await environment.executable(named: "absent") == nil)
    }

    @Test func theRealShellsEnvironmentIsUsed() async throws {
        let directory = try TestDirectory()
        let shell = directory.url.appendingPathComponent("shell")
        try Data("#!/bin/sh\nprintf 'noise'\nMARKER=from-shell exec /bin/sh -c \"$4\"\n".utf8).write(to: shell)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shell.path)
        let runner = LoginShellStepRunner(environment: LoginShellEnvironment(shellPath: shell.path, fallback: ["MARKER": "fallback"]))
        let result = try await runner.runScript(.sh, code: "printf %s \"$MARKER\"", workingDirectory: directory.url.path, variables: [:]) { _ in }
        #expect(result.standardOutput == "from-shell")
    }
}
