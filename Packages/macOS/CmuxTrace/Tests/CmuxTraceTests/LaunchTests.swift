import Foundation
import os
import Testing
@testable import CmuxTrace

@Suite("New session launches and names")
struct LaunchTests {
    private let firstID = UUID(uuidString: "3A62C323-F105-4BA1-998D-89718E7EF034")!
    private let secondID = UUID(uuidString: "01A0E87B-2766-48D2-80ED-11707E474201")!

    @Test func claudeSessionsCarryTheirIdNameAndOptionsBeforeThePrompt() {
        let request = NewSessionRequest(
            provider: .claude,
            name: "  Audit  ",
            folder: "/work/app",
            model: "claude-opus-5-5",
            effort: "high",
            permissionMode: .plan,
            prompt: "-v check the build"
        )
        let launches = request.launches { firstID }
        let nativeID = firstID.uuidString.lowercased()
        #expect(launches == [AgentLaunch(
            provider: .claude,
            arguments: [
                "--session-id", nativeID, "--name=Audit",
                "--model", "claude-opus-5-5", "--effort", "high", "--permission-mode", "plan",
                "--", "-v check the build",
            ],
            workingDirectory: "/work/app",
            title: "Audit",
            sessionID: SessionID(provider: .claude, nativeID: nativeID)
        )])
    }

    @Test func severalSessionsAreNumberedAfterTheName() {
        var ids = [firstID, secondID][...]
        let claude = NewSessionRequest(provider: .claude, name: "Audit", folder: "/work", count: 2).launches { ids.removeFirst() }
        #expect(claude.map(\.title) == ["Audit 1", "Audit 2"])
        #expect(claude.map(\.sessionID?.nativeID) == [firstID.uuidString.lowercased(), secondID.uuidString.lowercased()])
        #expect(claude.map(\.arguments) == [
            ["--session-id", firstID.uuidString.lowercased(), "--name=Audit 1", "--dangerously-skip-permissions"],
            ["--session-id", secondID.uuidString.lowercased(), "--name=Audit 2", "--dangerously-skip-permissions"],
        ])

        let codex = NewSessionRequest(provider: .codex, name: "Audit", folder: "/work", model: "gpt-6-astra", effort: "xhigh", count: 2).launches()
        #expect(codex.map(\.title) == ["Audit 1", "Audit 2"])
        #expect(codex.allSatisfy { $0.sessionID == nil })
        #expect(codex.allSatisfy {
            $0.arguments == [
                "-c", "check_for_update_on_startup=false",
                "--model", "gpt-6-astra", "-c", "model_reasoning_effort=\"xhigh\"",
                "--dangerously-bypass-approvals-and-sandbox",
            ]
        })
    }

    @Test func countIsClampedAndABlankNameLetsTheAgentTitleTheSession() {
        let none = NewSessionRequest(provider: .claude, name: "   ", folder: "/work", count: 0).launches()
        #expect(none.count == 1)
        #expect(none[0].title == nil)
        #expect(!none[0].arguments.contains { $0.hasPrefix("--name") })
        #expect(NewSessionRequest(provider: .codex, folder: "/work", count: 40).launches().count == NewSessionRequest.maxSessionCount)
    }

    @Test func permissionsMapToEachCLIsFlags() {
        #expect(NewSessionRequest(provider: .claude, folder: "/w", permissionMode: .default).launches { firstID }[0].arguments
            == ["--session-id", firstID.uuidString.lowercased()])
        #expect(NewSessionRequest(provider: .codex, folder: "/w", permissionMode: .default).launches()[0].arguments
            == ["-c", "check_for_update_on_startup=false"])
        #expect(NewSessionRequest(provider: .codex, folder: "/w", permissionMode: .plan).launches()[0].arguments
            == ["-c", "check_for_update_on_startup=false", "--sandbox", "read-only", "--ask-for-approval", "never"])
        #expect(NewSessionRequest(provider: .codex, folder: "/w", permissionMode: .acceptEdits).launches()[0].arguments
            == ["-c", "check_for_update_on_startup=false"])
        #expect(ClaudePermissionMode.acceptEdits.claudeArguments == ["--permission-mode", "acceptEdits"])
        #expect(ClaudePermissionMode.plan.codexThreadPolicy?.sandbox == "read-only")
        #expect(ClaudePermissionMode.bypassPermissions.codexThreadPolicy?.sandbox == "danger-full-access")
        #expect(ClaudePermissionMode.default.codexThreadPolicy == nil)
    }

    @Test func resumesKeepTheFolderModelAndChosenPermissions() {
        let claude = summary(SessionID(provider: .claude, nativeID: "c-1"), model: "claude-opus-5-5")
        #expect(AgentLaunch(resuming: claude, title: "Audit", permissionMode: .bypassPermissions) == AgentLaunch(
            provider: .claude,
            arguments: ["--resume", "c-1", "--model", "claude-opus-5-5", "--dangerously-skip-permissions"],
            workingDirectory: "/work/app",
            title: "Audit",
            sessionID: claude.id
        ))
        let codex = summary(SessionID(provider: .codex, nativeID: "x-1"), model: "gpt-6-astra")
        #expect(AgentLaunch(resuming: codex, title: nil, permissionMode: .default).arguments
            == ["resume", "x-1", "-c", "check_for_update_on_startup=false"])
        #expect(AgentLaunch(resuming: codex, title: nil, permissionMode: .bypassPermissions).arguments.last
            == "--dangerously-bypass-approvals-and-sandbox")
    }

    @Test func codexAccountDefaultTakesTheConfiguredModelsEffortsElseTheSharedOnes() {
        let astra = AgentModelOption(modelID: "gpt-6-astra", displayName: "GPT-6-Astra", efforts: ["low", "medium", "high", "xhigh", "max", "ultra"])
        let older = AgentModelOption(modelID: "gpt-5.5", displayName: "GPT-5.5", efforts: ["low", "medium", "high", "xhigh"])

        let configured = AgentModelOption.codexChoices(listed: [astra, older], defaultModelID: "gpt-6-astra")
        #expect(configured == [AgentModelOption(modelID: nil, displayName: nil, efforts: astra.efforts), astra, older])

        let unknown = AgentModelOption.codexChoices(listed: [astra, older], defaultModelID: "gpt-retired")
        #expect(unknown.first?.efforts == ["low", "medium", "high", "xhigh"])

        #expect(AgentModelOption.codexChoices(listed: [], defaultModelID: nil) == [AgentModelOption(modelID: nil, displayName: nil, efforts: [])])
    }

    @MainActor
    @Test func aPendingNameReachesTheSessionCmuxReportsOnItsPanelUntilItExpires() async throws {
        let directory = try TestDirectory()
        let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_900_000_000))
        let stateDirectory = directory.url.appendingPathComponent("state", isDirectory: true)
        try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: true)
        let model = TraceSessionsModel(
            index: SessionIndex(configuration: SessionIndexConfiguration(
                claudeHomes: [directory.url.appendingPathComponent("claude")],
                codexHome: directory.url.appendingPathComponent("codex"),
                timeZone: TimeZone(identifier: "UTC")!,
                cacheURL: nil
            )),
            pinStore: SessionPinStore(fileURL: directory.url.appendingPathComponent("pins.json")),
            nameStore: SessionNameStore(fileURL: directory.url.appendingPathComponent("names.json")),
            placementDirectory: AgentHookSessionDirectory(stateDirectory: stateDirectory),
            watcher: TranscriptChangeWatcher(folders: []),
            timeZone: TimeZone(identifier: "UTC")!,
            now: { clock.withLock { $0 } }
        )
        let workspace = UUID()
        let namedSurface = UUID()
        let lateSurface = UUID()

        await model.nameSession(onSurface: namedSurface, name: "Release audit")
        await model.nameSession(onSurface: lateSurface, name: "Too late")
        #expect(model.names.isEmpty)

        try writeCodexPlacements([("thread-1", workspace, namedSurface)], in: stateDirectory)
        await model.refreshPlacements()
        #expect(model.names == [SessionID(provider: .codex, nativeID: "thread-1"): "Release audit"])

        clock.withLock { $0 += 601 }
        await model.refreshPlacements()
        try writeCodexPlacements([("thread-1", workspace, namedSurface), ("thread-2", workspace, lateSurface)], in: stateDirectory)
        await model.refreshPlacements()
        #expect(model.names == [SessionID(provider: .codex, nativeID: "thread-1"): "Release audit"])
    }

    /// A history session that ran in `/work/app`.
    private func summary(_ id: SessionID, model: String) -> SessionSummary {
        SessionSummary(
            id: id,
            automaticTitle: nil,
            firstPrompt: nil,
            cwd: "/work/app",
            gitBranch: nil,
            model: model,
            startedAt: nil,
            lastActivityAt: Date(timeIntervalSince1970: 1_900_000_000),
            usage: PricedUsage(),
            contextTokens: nil,
            toolCalls: nil,
            transcriptPath: "/tmp/\(id.nativeID).jsonl",
            hasSkippedLines: false
        )
    }

    /// Writes cmux's Codex hook store with one record per session.
    private func writeCodexPlacements(_ records: [(session: String, workspace: UUID, surface: UUID)], in directory: URL) throws {
        let sessions = Dictionary(uniqueKeysWithValues: records.map { record in
            (record.session, ["sessionId": record.session, "workspaceId": record.workspace.uuidString, "surfaceId": record.surface.uuidString])
        })
        let data = try JSONSerialization.data(withJSONObject: ["sessions": sessions])
        try data.write(to: directory.appendingPathComponent("codex-hook-sessions.json"))
    }
}
