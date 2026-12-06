public import Foundation

/// Bundled team skills installed only into namespaced, app-owned files.
public struct TeamRoleSkills: Sendable {
    public let home: URL
    private static let ownership = "<!-- vmux app-owned role skill -->"
    private let resources: URL
    enum IsolationError: Error, Equatable { case testTargetsLiveHome }

    /// Keeps tagged acceptance runs from replacing the skills used by live teams.
    public static var defaultHome: URL {
        let path = ProcessInfo.processInfo.environment["VMUX_ROLE_SKILLS_HOME"] ?? ""
        guard path.hasPrefix("/") else { return FileManager.default.homeDirectoryForCurrentUser }
        return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
    }

    /// Uses the real user skill roots with an injectable home and bundle for tests.
    public init(home: URL = Self.defaultHome, resources: URL? = nil) {
        self.home = home
        self.resources = resources ?? Bundle.module.resourceURL!.appendingPathComponent("TeamRoles")
    }

    /// Returns the provider's user skill file, as read by Claude Code or Codex 0.162.0.
    public func path(_ name: String, provider: SessionProvider) -> URL {
        home.appendingPathComponent(provider == .claude ? ".claude/skills" : ".agents/skills")
            .appendingPathComponent(name).appendingPathComponent("SKILL.md")
    }

    /// Reads the reviewed team and role text, then the user's optional working rules.
    public func context(role: SessionLinkRole, workingRules: String = "") throws -> String {
        let names = ["vmux-team", role.skillName]
        var texts = try names.map { try String(contentsOf: resources.appendingPathComponent($0).appendingPathComponent("SKILL.md"), encoding: .utf8) }
        if !workingRules.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            texts.append("## Your user's own working rules\n\n" + workingRules)
        }
        return texts.joined(separator: "\n\n")
    }

    /// Installs missing skills and replaces only regular files carrying the app's ownership mark.
    /// - Returns: Whether a file the members read got new text (a new build's roles): the
    ///   members already running read the old one, so the app tells them to read it again.
    @discardableResult
    public func install() throws -> Bool {
        let files = FileManager.default
        // Tests exercise real startup paths too. A missing fixture override must fail before any write.
        let environment = ProcessInfo.processInfo.environment
        let executable = CommandLine.arguments.first ?? ""
        let isTest = executable.contains(".xctest/") || executable.hasSuffix(".xctest")
            || environment["XCTestConfigurationFilePath"] != nil || environment["XCTestBundlePath"] != nil
        let isApp = Bundle.main.bundleURL.pathExtension == "app"
        if (!isApp || isTest), home.standardizedFileURL.resolvingSymlinksInPath()
            == files.homeDirectoryForCurrentUser.standardizedFileURL.resolvingSymlinksInPath() {
            throw IsolationError.testTargetsLiveHome
        }
        var changed = false
        for provider in SessionProvider.allCases {
            for name in ["vmux-team", "vmux-ceo", "vmux-cto", "vmux-lead", "vmux-worker"] {
                let target = path(name, provider: provider)
                let folder = target.deletingLastPathComponent()
                let folderValues = try? folder.resourceValues(forKeys: [.isSymbolicLinkKey])
                if folderValues?.isSymbolicLink == true { continue }
                if files.fileExists(atPath: target.path) {
                    let values = try target.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                    guard values.isRegularFile == true, values.isSymbolicLink != true,
                          (try String(contentsOf: target, encoding: .utf8)).hasSuffix(Self.ownership + "\n") else { continue }
                } else if files.fileExists(atPath: folder.path) {
                    // A pre-existing skill directory belongs to the user, even without SKILL.md.
                    continue
                }
                let source = resources.appendingPathComponent(name).appendingPathComponent("SKILL.md")
                let text = try String(contentsOf: source, encoding: .utf8) + "\n" + Self.ownership + "\n"
                // The same text again is left as it is: nothing for the members to read anew.
                if (try? String(contentsOf: target, encoding: .utf8)) == text { continue }
                try files.createDirectory(at: folder, withIntermediateDirectories: true)
                try text.write(to: target, atomically: true, encoding: .utf8)
                changed = true
            }
        }
        return changed
    }
}
