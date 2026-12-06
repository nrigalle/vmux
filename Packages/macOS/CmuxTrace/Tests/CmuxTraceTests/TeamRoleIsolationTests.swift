import Foundation
import Testing
@testable import CmuxTrace

struct TeamRoleIsolationTests {
    /// A test invoking real startup without an isolated home cannot replace live team skills.
    @Test func installerRefusesLiveHomeInTestProcess() {
        // Missing resources make even a broken guard fail before any live file can be written.
        let missingResources = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let installer = TeamRoleSkills(home: FileManager.default.homeDirectoryForCurrentUser, resources: missingResources)
        #expect(throws: TeamRoleSkills.IsolationError.testTargetsLiveHome) {
            try installer.install()
        }
    }

    /// Tagged runs resolve both installation and introduction paths to the same isolated home.
    @Test func configuredSkillHomeIsSharedByInstallerAndPrompt() {
        let setting = ProcessInfo.processInfo.environment["VMUX_ROLE_SKILLS_HOME"] ?? ""
        let expected = setting.hasPrefix("/")
            ? URL(fileURLWithPath: setting, isDirectory: true).standardizedFileURL
            : FileManager.default.homeDirectoryForCurrentUser
        let installer = TeamRoleSkills()
        let prompt = SessionLinkPrompt(workspaceName: "Isolation")
        #expect(installer.home == expected)
        #expect(prompt.skills.home == expected)
        #expect(installer.path("vmux-team", provider: .claude) == prompt.skills.path("vmux-team", provider: .claude))
    }
}
