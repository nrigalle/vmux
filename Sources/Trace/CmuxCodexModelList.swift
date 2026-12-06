import CmuxTrace
import Darwin
import Foundation

/// Codex's list of models on this Mac, read from the Codex the app itself starts.
///
/// The app starts an agent by typing its command into a terminal's shell, so the Codex it
/// runs is the one the person's own terminals find. The list is read from that same Codex:
/// first the one cmux recorded running in its terminals last (its hooks write the executable
/// each agent ran), else the one the person's interactive shell finds, else one of the usual
/// install places. It is asked with `codex debug models`; when that gives nothing, Codex's own
/// cache of the same catalog is read. A list that cannot be read says what was tried: it is
/// never an empty list, and never read as "not installed".
struct CmuxCodexModelList: Sendable {
    /// What a reading gives.
    enum Reading: Equatable, Sendable {
        /// The models Codex shows, and the Codex they were read from (nil when only its cache
        /// could be read and no Codex was found).
        case listed([AgentModelOption], executable: String?)
        /// Nothing could be read: why, in words for the person.
        case unreadable(String)
    }

    /// The folder of cmux's hook records (`codex-hook-sessions.json`).
    let hookState: URL
    /// Codex's own folder (`CODEX_HOME`, else `~/.codex`), where its cache is.
    let codexHome: URL
    /// Runs a command in the person's interactive login shell and answers what it printed;
    /// nil when it failed or took too long.
    let shell: @Sendable (String) async -> String?
    /// Where Codex is installed when nothing else says.
    let knownPlaces: [String]

    init(hookState: URL, codexHome: URL, shell: @escaping @Sendable (String) async -> String?, knownPlaces: [String]) {
        self.hookState = hookState
        self.codexHome = codexHome
        self.shell = shell
        self.knownPlaces = knownPlaces
    }

    /// The reading the app does on this Mac: the person's own home, shell and Codex folder.
    static func live(environment: [String: String], home: URL, hookState: URL) -> CmuxCodexModelList {
        let shellPath = environment["SHELL"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? "/bin/zsh"
        let codexHome = environment["CODEX_HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? home.appendingPathComponent(".codex", isDirectory: true)
        return CmuxCodexModelList(
            hookState: hookState,
            codexHome: codexHome,
            // `-i` reads the person's interactive setup, where a PATH like `~/.local/bin` is
            // usually added: a new terminal finds Codex that way.
            shell: { command in
                guard let run = await run(shellPath, ["-ilc", command], timeout: .seconds(10)), run.status == 0 else { return nil }
                return String(decoding: run.output, as: UTF8.self)
            },
            knownPlaces: [home.appendingPathComponent(".local/bin/codex").path, "/opt/homebrew/bin/codex", "/usr/local/bin/codex"]
        )
    }

    /// Reads the list: from the Codex found, else from Codex's cache.
    func read() async -> Reading {
        let codex = await executable()
        if let codex, let run = await Self.run(codex, ["debug", "models"], timeout: .seconds(20)), run.status == 0 {
            let models = Self.models(fromCatalog: run.output)
            if !models.isEmpty { return .listed(models, executable: codex) }
        }
        let cache = codexHome.appendingPathComponent("models_cache.json")
        if let data = try? Data(contentsOf: cache) {
            let models = Self.models(fromCatalog: data)
            if !models.isEmpty { return .listed(models, executable: codex) }
        }
        guard let codex else {
            let places = ["the Codex cmux last ran", "your shell's PATH"] + knownPlaces
            return .unreadable("Codex was not found on this Mac (looked at \(places.joined(separator: ", "))), and its model cache \(cache.path) could not be read.")
        }
        return .unreadable("`\(codex) debug models` gave no list, and Codex's model cache \(cache.path) could not be read.")
    }

    /// The Codex the app starts: the executable cmux's records show its terminals ran last,
    /// else the one the person's interactive shell finds, else one of the usual places. Only
    /// a file that is there and can be run counts.
    func executable() async -> String? {
        if let recorded = Self.lastRecordedCodex(in: hookState) { return recorded }
        if let printed = await shell("command -v codex"),
           let path = printed.split(whereSeparator: \.isNewline).map(String.init).reversed().first(where: Self.isRunnable) {
            return path
        }
        return knownPlaces.first(where: Self.isRunnable)
    }

    /// The executable of the Codex agent cmux's hooks recorded last, among those still there.
    static func lastRecordedCodex(in hookState: URL) -> String? {
        guard let data = try? Data(contentsOf: hookState.appendingPathComponent("codex-hook-sessions.json")),
              let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sessions = file["sessions"] as? [String: Any] else { return nil }
        let launched: [(path: String, at: Double)] = sessions.values.compactMap { value in
            guard let record = value as? [String: Any],
                  let command = record["launchCommand"] as? [String: Any],
                  let path = command["executablePath"] as? String else { return nil }
            return (path, (record["updatedAt"] as? NSNumber)?.doubleValue ?? 0)
        }
        return launched.sorted { $0.at > $1.at }.map(\.path).first(where: isRunnable)
    }

    /// Whether a path is an absolute one to a file that can be run.
    private static func isRunnable(_ path: String) -> Bool {
        path.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: path)
    }

    /// The models a catalog shows, as `codex debug models` prints it and Codex caches it: the
    /// listed ones (visibility "list"), each with its name and the efforts it runs at.
    static func models(fromCatalog data: Data) -> [AgentModelOption] {
        guard let catalog = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = catalog["models"] as? [[String: Any]] else { return [] }
        var seen: Set<String> = []
        return models.compactMap { model in
            guard model["visibility"] as? String == "list",
                  let id = (model["slug"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty,
                  seen.insert(id).inserted else { return nil }
            let name = (model["display_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let efforts = (model["supported_reasoning_levels"] as? [[String: Any]] ?? []).compactMap { $0["effort"] as? String }
            return AgentModelOption(modelID: id, displayName: name.flatMap { $0.isEmpty ? nil : $0 } ?? id, efforts: efforts)
        }
    }

    /// Runs a program with no input and answers its exit status and what it printed, nil when
    /// it could not start or ran past `timeout` (it is then stopped). The waiting happens on a
    /// thread of its own. What it prints is read as it comes, without waiting on the pipe: once
    /// the program ended, what is there is taken, so a program it left running in the
    /// background cannot hold the reading.
    static func run(_ executable: String, _ arguments: [String], timeout: Duration) async -> (status: Int32, output: Data)? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: runWaiting(executable, arguments, timeout: timeout))
            }
        }
    }

    /// The blocking part of ``run(_:_:timeout:)``.
    private static func runWaiting(_ executable: String, _ arguments: [String], timeout: Duration) -> (status: Int32, output: Data)? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        do { try process.run() } catch { return nil }
        let deadline = Date().addingTimeInterval(Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18)
        let descriptor = pipe.fileHandleForReading.fileDescriptor
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        /// Takes what the pipe holds now; false once every writer closed it.
        func drain() -> Bool {
            while true {
                let count = Darwin.read(descriptor, &buffer, buffer.count)
                if count > 0 { output.append(contentsOf: buffer[0..<count]); continue }
                return count < 0
            }
        }
        while drain(), process.isRunning {
            guard Date() < deadline else {
                process.terminate()
                return nil
            }
            usleep(10_000)
        }
        // It closed what it prints to, or it ended: what is left is taken, and its end awaited.
        _ = drain()
        while process.isRunning {
            guard Date() < deadline else {
                process.terminate()
                return nil
            }
            usleep(10_000)
        }
        _ = drain()
        return (process.terminationStatus, output)
    }
}
