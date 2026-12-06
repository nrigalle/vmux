import CMUXAgentLaunch
import Darwin
import Foundation

// MARK: - Team delivery, caller identity and the watch (team commands, round 2, 6 Dec 2026)
//
// Fixes from TEAM-REVIEW's hold of 613085cc945 (seats/TEAM-REVIEW/REVIEW.md):
// - Appends are one O_APPEND write under a lock on the file (finding 1: parallel senders lost
//   lines when two processes seeked to the same end).
// - One read mark, the team scripts' own (lead decision): the lock `state/ping-locks/<SEAT>`,
//   the checkpoint `state/ping-locks/<SEAT>.json` and its export `state/read-mark/<SEAT>`. A
//   line delivered by any tool is never typed again by another.
// - Only a proven submit counts (finding 2: an UNVERIFIED paste was taken as SUBMITTED).
// - The caller is the pane it runs in, not only its `TEAM_SEAT` (finding 8).
// - `cmux team watch` wakes the builder and lead of a stalled unit once (finding 10). No typed
//   re-delivery sweep: the app's hook-delivered inbox becomes the one path (lead, 16:08Z).

/// A seat's mailbox against its read mark, read under the seat's delivery lock.
struct VmuxTeamMailState {
    /// The scripts' checkpoint as stored (empty when there is none yet).
    var checkpoint: [String: Any]
    /// Delivered through here (the confirmed position on the file as it is now).
    var start: VmuxTeamMailbox.Position
    /// The mailbox's last complete line.
    var end: VmuxTeamMailbox.Position

    /// The lines waiting, nil when there are none.
    var pending: ClosedRange<Int>? { VmuxTeamMailbox.pending(from: start, to: end) }
}

/// The outcome of one delivery: `NOTHING NEW`, `SUBMITTED` or `UNSUBMITTED`, why, and the
/// lines delivered through once it ended (the read mark).
struct VmuxTeamDelivery {
    var word: String
    var detail: String
    var mark: Int
}

/// Who runs a team command: the seat of the pane it runs in when that can be told (proven),
/// else only its `TEAM_SEAT` (a claim), else nobody (the person's own terminal).
struct VmuxTeamCaller {
    var seat: String?
    var proven: Bool
    /// Why the claim is not proven, for a refusal that needs a proof; nil when proven.
    var why: String?
}

extension CMUXCLI {
    // MARK: Appends

    /// Appends text to a file, creating it; false when it cannot be written. See
    /// ``vmuxTeamAppendLine(_:to:)``.
    @discardableResult
    static func vmuxTeamAppend(_ text: String, to path: String) -> Bool {
        vmuxTeamWrite(text, to: path) != nil
    }

    /// Appends text to a file and gives the number of its last line written (complete lines up
    /// to the end of this write, so a later append does not shift it); nil when it cannot be
    /// written. O(file size) for the count; mailboxes are small.
    static func vmuxTeamAppendLine(_ text: String, to path: String) -> Int? {
        guard let end = vmuxTeamWrite(text, to: path), let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: end) else { return end == 0 ? 0 : nil }
        return data.reduce(0) { $0 + ($1 == UInt8(ascii: "\n") ? 1 : 0) }
    }

    /// One `write` with O_APPEND under an exclusive lock on the file itself, creating the file
    /// and its folder: concurrent writers (other `cmux team` processes, the scripts' Python
    /// appends, which are O_APPEND too) never overwrite each other and each line stays whole.
    /// TEAM-REVIEW finding 1: seek-to-end then write kept 35-39 of 40 parallel lines. Returns
    /// the file offset just after this write, nil on failure.
    static func vmuxTeamWrite(_ text: String, to path: String) -> Int? {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let descriptor = open(path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        flock(descriptor, LOCK_EX)
        defer { flock(descriptor, LOCK_UN) }
        let bytes = Array(text.utf8)
        var written = 0
        while written < bytes.count {
            let count = bytes.withUnsafeBytes { write(descriptor, $0.baseAddress! + written, bytes.count - written) }
            if count < 0 {
                if errno == EINTR { continue }
                return nil
            }
            written += count
        }
        // O_APPEND moved the offset to the end of this write (or left it at 0 when nothing was written).
        let end = bytes.isEmpty ? lseek(descriptor, 0, SEEK_END) : lseek(descriptor, 0, SEEK_CUR)
        return end >= 0 ? Int(end) : nil
    }

    /// Replaces a file's content at once (temporary file, then rename), creating its folder.
    @discardableResult
    static func vmuxTeamPublish(_ data: Data, to path: String) -> Bool {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        return (try? data.write(to: URL(fileURLWithPath: path), options: .atomic)) != nil
    }

    // MARK: Read mark (the scripts' own)

    /// Runs `body` holding the seat's delivery lock (`state/ping-locks/<SEAT>`, flock, the one
    /// `notify_due.py` takes): one delivery of a seat at a time, whichever tool. With `wait`
    /// false a busy seat is skipped (nil), as the scripts' sweep does.
    static func vmuxTeamWithSeatLock<T>(_ seat: String, files: VmuxTeamFiles, wait: Bool = true, _ body: () -> T) -> T? {
        try? FileManager.default.createDirectory(atPath: files.state + "/ping-locks", withIntermediateDirectories: true)
        let lock = open(files.seatLock(seat), O_CREAT | O_RDWR | O_APPEND | O_CLOEXEC, 0o644)
        guard lock >= 0 else { return nil }
        defer { close(lock) }
        guard flock(lock, wait ? LOCK_EX : LOCK_EX | LOCK_NB) == 0 else { return nil }
        defer { flock(lock, LOCK_UN) }
        return body()
    }

    /// The seat's mailbox against its read mark: the checkpoint's confirmed position when it
    /// belongs to the mailbox as it is now, else the exported `read-mark` count, else nothing
    /// delivered. A mailbox that is missing has nothing waiting. O(mailbox bytes past the mark).
    static func vmuxTeamMailState(seat: String, files: VmuxTeamFiles) -> VmuxTeamMailState {
        let checkpoint = (try? Data(contentsOf: URL(fileURLWithPath: files.checkpoint(seat))))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let empty = VmuxTeamMailbox.Position()
        let descriptor = open(files.mailbox(seat), O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return VmuxTeamMailState(checkpoint: checkpoint, start: empty, end: empty) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { return VmuxTeamMailState(checkpoint: checkpoint, start: empty, end: empty) }
        let device = Int64(info.st_dev)
        let inode = UInt64(info.st_ino)
        let size = Int(info.st_size)
        var stored = VmuxTeamMailbox.confirmed(in: checkpoint)
        if stored == nil, let marked = Int(((try? String(contentsOfFile: files.readMark(seat), encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)), marked > 0 {
            // Only an exported count (a mark written by hand): find its offset on the file.
            let bytes = (try? handle.read(upToCount: size)) ?? Data()
            var position = VmuxTeamMailbox.Position(inode: inode, device: device)
            for (index, byte) in bytes.enumerated() where byte == UInt8(ascii: "\n") && position.lines < marked {
                position.lines += 1
                position.offset = index + 1
            }
            stored = position
        }
        let start = VmuxTeamMailbox.start(stored, device: device, inode: inode, size: size)
        _ = try? handle.seek(toOffset: UInt64(start.offset))
        let tail = (try? handle.read(upToCount: max(0, size - start.offset))) ?? Data()
        return VmuxTeamMailState(checkpoint: checkpoint, start: start, end: VmuxTeamMailbox.advance(start, over: tail))
    }

    /// Stores a checkpoint and exports its line count to `read-mark`, as the scripts do (a
    /// complete file each, by rename). Called under the seat's lock.
    static func vmuxTeamSaveCheckpoint(_ checkpoint: [String: Any], seat: String, files: VmuxTeamFiles) {
        if let data = try? JSONSerialization.data(withJSONObject: checkpoint, options: [.sortedKeys]) {
            vmuxTeamPublish(data + Data("\n".utf8), to: files.checkpoint(seat))
        }
        let lines = VmuxTeamMailbox.confirmed(in: checkpoint)?.lines ?? 0
        vmuxTeamPublish(Data("\(lines)\n".utf8), to: files.readMark(seat))
    }

    /// Marks the seat's whole mailbox delivered (a new seat's brief already points at it).
    static func vmuxTeamMarkAllRead(seat: String, files: VmuxTeamFiles) {
        _ = vmuxTeamWithSeatLock(seat, files: files) {
            let state = vmuxTeamMailState(seat: seat, files: files)
            vmuxTeamSaveCheckpoint(VmuxTeamMailbox.confirming(state.checkpoint, at: state.end, now: Int(Date().timeIntervalSince1970)), seat: seat, files: files)
        }
    }

    // MARK: Deliver

    /// Under the seat's delivery lock: the lines past its read mark are pointed at by one typed
    /// line; the mark moves to the last of them only when that line is proven submitted (the
    /// agent's own submit event, or its transcript when the event stream is refused). A failed
    /// attempt counts in the checkpoint (`failures`, `last_attempt`) and leaves the lines
    /// pending. A wake the scripts' sweep typed but did not confirm is first looked for in the
    /// seat's transcript, so it is not typed again when it did arrive. Nil when `wait` is false
    /// and another delivery holds the seat. Only registry seats are typed into.
    func vmuxTeamDeliver(seat: String, files: VmuxTeamFiles, client: SocketClient, wait: Bool = true) -> VmuxTeamDelivery? {
        guard FileManager.default.fileExists(atPath: files.seatFolder(seat)) else {
            return VmuxTeamDelivery(word: "UNSUBMITTED", detail: "no seat folder \(files.seatFolder(seat))", mark: 0)
        }
        return Self.vmuxTeamWithSeatLock(seat, files: files, wait: wait) { () -> VmuxTeamDelivery in
            var state = Self.vmuxTeamMailState(seat: seat, files: files)
            let now = Int(Date().timeIntervalSince1970)
            let entry = Self.vmuxTeamSeats(files)[seat]
            if let attempt = VmuxTeamMailbox.pendingAttempt(in: state.checkpoint), attempt.end.lines > state.start.lines,
               attempt.end.lines <= state.end.lines, attempt.end.inode == state.end.inode, let entry,
               let transcript = Self.claudeTranscriptPath(surfaceId: Self.vmuxTeamTarget(entry).surface),
               Self.vmuxTeamTranscriptHolds(attempt.words, transcript: transcript) {
                state.checkpoint = VmuxTeamMailbox.confirming(state.checkpoint, at: attempt.end, now: now)
                state.start = attempt.end
                Self.vmuxTeamSaveCheckpoint(state.checkpoint, seat: seat, files: files)
            }
            guard let lines = state.pending else {
                return VmuxTeamDelivery(word: "NOTHING NEW", detail: "\(state.end.lines) mailbox lines, all delivered", mark: state.start.lines)
            }
            let waiting = "lines \(lines.lowerBound)-\(lines.upperBound) wait in its mailbox"
            guard let entry else {
                return VmuxTeamDelivery(word: "UNSUBMITTED", detail: "not an open seat of this team; \(waiting)", mark: state.start.lines)
            }
            let tag = "t" + String(UUID().uuidString.lowercased().prefix(6))
            let typed = VmuxTeamMailbox.deliveryLine(seat: seat, mailbox: files.mailbox(seat), lines: lines, tag: tag)
            let result = vmuxTeamType(typed, entry: entry, client: client)
            guard result.submitted else {
                Self.vmuxTeamSaveCheckpoint(VmuxTeamMailbox.failing(state.checkpoint, now: now), seat: seat, files: files)
                return VmuxTeamDelivery(word: "UNSUBMITTED", detail: "\(result.detail); \(waiting)", mark: state.start.lines)
            }
            Self.vmuxTeamSaveCheckpoint(VmuxTeamMailbox.confirming(state.checkpoint, at: state.end, now: now), seat: seat, files: files)
            return VmuxTeamDelivery(word: "SUBMITTED", detail: "lines \(lines.lowerBound)-\(lines.upperBound): \(result.detail)", mark: state.end.lines)
        }
    }

    /// Whether a Claude transcript holds the text as a sent or queued prompt.
    static func vmuxTeamTranscriptHolds(_ text: String, transcript: String) -> Bool {
        switch ClaudeTranscriptEvidence.submitEvidence(text: text, since: 0, transcriptLines: ClaudeUsageReader.tailLines(ofFileAt: transcript, maxBytes: 524_288)) {
        case .sent, .queued: return true
        case .differs, .none: return false
        }
    }

    /// Types one line into the seat's agent pane, presses Enter apart, and waits for the agent's
    /// own submit event (or its transcript when the event stream is refused): the guaranteed
    /// paste of `cmux paste --submit`. Nothing is typed into a pane with no agent, a draft or a
    /// dialog. Submitted only on an `OK ... submitted` result: an `UNVERIFIED` one (typed and
    /// Enter pressed, the box empty, no proof) is not (TEAM-REVIEW finding 2).
    func vmuxTeamType(_ text: String, entry: VmuxTeamSeat, client: SocketClient) -> (submitted: Bool, detail: String) {
        let (workspace, surface) = Self.vmuxTeamTarget(entry)
        let scan = ForegroundAgentScan.snapshot(appTerminals: appTerminalNames(client: client))
        let pane = preparedPane(params: ["workspace_id": workspace, "surface_id": surface], handle: entry.surfaceRef, scan: scan, client: client)
        guard pane.verdict.isAgent else { return (false, "no agent runs in its pane \(entry.surfaceRef); nothing typed") }
        do { try refuseOverDraftOrDialog(pane, kind: .text, command: "team send", client: client) } catch { return (false, "\(error); nothing typed") }
        var cursor: Int64?
        var streamError: String?
        do { cursor = try readSubmitEvents(after: nil, client: client).latest } catch { streamError = Self.oneLine(error) }
        let sentAt = Date().timeIntervalSince1970
        do {
            _ = try client.sendV2(method: "terminal.paste", params: ["workspace_id": workspace, "surface_id": surface, "text": text, "submit_key": "none"])
        } catch {
            return (false, "the paste failed: \(error)")
        }
        pane.typedAt = Date()
        awaitGuaranteedSubmits([pane], text: text, sentAt: sentAt, cursor: cursor, streamError: streamError, client: client)
        let line = pane.line ?? "no result"
        return (!pane.failed && line.hasPrefix("OK ") && line.contains(" submitted"), line)
    }

    // MARK: Panes

    /// One terminal pane of the app's tree.
    struct VmuxTeamPane {
        var workspace: String
        var surface: String
        var ref: String
        var title: String
        var tty: String
    }

    /// Every pane of the app's tree (all windows); empty when the app does not answer.
    static func vmuxTeamPanes(client: SocketClient) -> [VmuxTeamPane] {
        guard let tree = try? client.sendV2(method: "system.tree", params: ["all_windows": true]) else { return [] }
        var panes: [VmuxTeamPane] = []
        for window in tree["windows"] as? [[String: Any]] ?? [] {
            for workspace in window["workspaces"] as? [[String: Any]] ?? [] {
                let space = (workspace["id"] as? String) ?? ""
                for pane in workspace["panes"] as? [[String: Any]] ?? [] {
                    for surface in pane["surfaces"] as? [[String: Any]] ?? [] {
                        guard let id = surface["id"] as? String else { continue }
                        panes.append(VmuxTeamPane(workspace: space, surface: id, ref: (surface["ref"] as? String) ?? id,
                                                  title: (surface["title"] as? String) ?? "", tty: vmuxTeamTTYName((surface["tty"] as? String) ?? "")))
                    }
                }
            }
        }
        return panes
    }

    /// A terminal's name without `/dev/` (`ttys012`).
    static func vmuxTeamTTYName(_ name: String) -> String {
        name.hasPrefix("/dev/") ? String(name.dropFirst(5)) : name
    }

    // MARK: Caller

    /// One process's kernel record; nil when it is gone.
    static func vmuxTeamProcess(_ pid: pid_t) -> kinfo_proc? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info
    }

    /// A process's controlling terminal (`ttys012`); nil when it has none.
    static func vmuxTeamTerminal(of info: kinfo_proc) -> String? {
        let device = info.kp_eproc.e_tdev
        guard device != -1, device != 0, let name = devname(device, S_IFCHR) else { return nil }
        return String(cString: name)
    }

    /// The controlling terminal of the nearest process from this one up that has one: an
    /// agent's tool shell has none (it runs in its own session), the agent itself holds its
    /// pane's. Nil when no ancestor has a terminal (a detached process). O(depth) sysctl calls.
    static func vmuxTeamControllingTTY() -> String? {
        var pid = getpid()
        for _ in 0..<64 where pid > 1 {
            guard let info = vmuxTeamProcess(pid) else { return nil }
            if let name = vmuxTeamTerminal(of: info) { return name }
            pid = info.kp_eproc.e_ppid
        }
        return nil
    }

    /// The app's pid: the peer of its socket (`LOCAL_PEERPID`). Nil when the client is not on
    /// a local socket (a relay) or the kernel does not say.
    static func vmuxTeamAppPID(client: SocketClient) -> pid_t? {
        if client.socketFD < 0 { try? client.connect() }
        guard client.socketFD >= 0 else { return nil }
        var pid: pid_t = 0
        var size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(client.socketFD, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0, pid > 0 else { return nil }
        return pid
    }

    /// The processes from this one's parent up to the app (or to the first without a parent),
    /// each with the pane id of its own environment and its terminal. Only `CMUX_SURFACE_ID`
    /// is kept from an environment: the rest holds secrets. O(depth) sysctl calls, a few ms.
    static func vmuxTeamAncestors(app: pid_t?) -> [VmuxTeamCallerProof.Ancestor] {
        let key = ClaudeAccountProcessIdentity.surfaceVariable
        var chain: [VmuxTeamCallerProof.Ancestor] = []
        var pid = getppid()
        for _ in 0..<64 where pid > 0 {
            guard let info = vmuxTeamProcess(pid) else { break }
            let surface = ClaudeAccountProcessIdentity.readArguments(of: pid, keeping: [key])?.environment[key]
            chain.append(.init(pid: pid, surface: surface, terminal: vmuxTeamTerminal(of: info)))
            if pid == app || pid == 1 { break }
            pid = info.kp_eproc.e_ppid
        }
        return chain
    }

    /// Who runs this command: the seat of the pane it runs in, proven by the environment of
    /// the agent above it, else by its terminal (``VmuxTeamCallerProof``); the seat is the one
    /// registered on that pane, else the pane's title when it is a seat name (a seat the
    /// scripts opened). Otherwise the `TEAM_SEAT` claim, unproven with the reason, or nobody
    /// (the person). Refused, exit 2: a claim the pane contradicts (TEAM-REVIEW round 1,
    /// finding 8), and a pane that cannot be told (one terminal for two panes, an agent on
    /// another terminal than its pane's; round 2). Costs one `system.tree` read, one snapshot
    /// read and O(depth) process reads.
    /// Team store (unit 1): the claim may also come from the pane's `by-pane` record, and the
    /// team's lead pane (its `lead` row, found again by stable pane id) proves the lead.
    func vmuxTeamCaller(seats: [String: VmuxTeamSeat], client: SocketClient, files: VmuxTeamFiles) -> VmuxTeamCaller {
        let claim = Self.vmuxTeamClaimedSeat(files)
        let tree = Self.vmuxTeamPanes(client: client)
        let app = Self.vmuxTeamAppPID(client: client)
        let panes = tree.map { VmuxTeamCallerProof.Pane(surface: $0.surface, title: $0.title, tty: $0.tty) }
        let surface: String
        switch VmuxTeamCallerProof.pane(ancestors: Self.vmuxTeamAncestors(app: app), app: app, terminal: Self.vmuxTeamControllingTTY(), panes: panes) {
        case .refused(let why): Self.vmuxTeamRefuse(why)
        case .unproven(let why): return VmuxTeamCaller(seat: claim, proven: false, why: why)
        case .pane(let id): surface = id
        }
        let pane = tree.first { $0.surface == surface }
        let lead = files.store.readSnapshot()?.lead.flatMap { $0.stableSurfaceID == VmuxLedger.none ? nil : $0 }
        let registered = (Array(seats.values) + (lead.map { [$0] } ?? [])).first { Self.vmuxTeamTarget($0).surface.caseInsensitiveCompare(surface) == .orderedSame }
        guard let proven = registered?.seat ?? pane.flatMap({ VmuxLedger.isSeatName($0.title) ? $0.title : nil }) else {
            return VmuxTeamCaller(seat: claim, proven: false, why: "this command runs in pane \(pane?.ref ?? surface), which holds no seat")
        }
        if let claim, claim != proven {
            Self.vmuxTeamRefuse("TEAM_SEAT is \(claim), but this command runs in \(proven)'s pane")
        }
        return VmuxTeamCaller(seat: proven, proven: true)
    }

    // MARK: watch

    /// `cmux team watch [--every <s>]`: one pass, or one every `<s>` seconds until stopped by
    /// its PID. Each pass tells a stalled unit's builder and its lead (else its opener) once per
    /// limit (`first=`, `max=`), in their mailboxes, then delivers: before, STALLED showed only
    /// in `team idle` and nobody was woken (TEAM-REVIEW finding 10). Prints one line per seat
    /// told. Cost a pass: O(units) plus one delivery per seat told.
    func runVmuxTeamWatch(args: [String], files: VmuxTeamFiles, client: SocketClient) throws {
        let every = optionValue(args, name: "--every").flatMap(Double.init)
        repeat {
            vmuxTeamWakeStalled(files: files, client: client)
            fflush(stdout)
            if let every { Thread.sleep(forTimeInterval: max(1, every)) }
        } while every != nil
    }

    /// Tells the builder and the lead (else the opener) of each stalled unit, once per unit and
    /// limit (`state/stalled-told.tsv`), and delivers to them.
    func vmuxTeamWakeStalled(files: VmuxTeamFiles, client: SocketClient) {
        guard let (_, ledger) = try? Self.vmuxTeamLedger(files) else { return }
        let toldPath = files.state + "/stalled-told.tsv"
        let told = Set(((try? String(contentsOfFile: toldPath, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init))
        let units = Dictionary(ledger.openUnits.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        for line in VmuxTeamSeats.stalled(ledger: ledger, now: Self.vmuxTeamClock(), readings: Self.vmuxTeamClockReadings(files)) {
            guard let name = line.split(separator: ":", maxSplits: 1).first.map(String.init), let unit = units[name] else { continue }
            let key = "\(name)\t\(line.contains("not started") ? "first" : "max")"
            guard !told.contains(key) else { continue }
            Self.vmuxTeamAppend(key + "\n", to: toldPath)
            var seats = [unit.builder, files.config.lead ?? unit.author].filter { VmuxLedger.isSeatName($0) }
            seats = seats.enumerated().filter { !seats[..<$0.offset].contains($0.element) }.map(\.element)
            for seat in seats where FileManager.default.fileExists(atPath: files.seatFolder(seat)) {
                Self.vmuxTeamAppend("\(VmuxTeamSeats.stamp().dropFirst(11)) from WATCH | STALLED \(line) | -\n", to: files.mailbox(seat))
                let result = vmuxTeamDeliver(seat: seat, files: files, client: client)
                print("\(VmuxTeamSeats.stamp()) STALLED \(line); told \(seat): \(result?.word ?? "BUSY")")
            }
        }
    }
}
