import Darwin
import Foundation

// Team orders (DESIGN.md §1 and §4 row 2, 6 Dec 2026). Orders and wakes ride the app's durable
// hook-delivered inbox (the agent message journal, F1), never typed text. This file holds the
// pure rules the CLI and the app share:
// - who may send an order: the order header is given only when the sender's pane is the
//   recipient's parent or the team's lead, read from the team's own pane records;
// - the nudge: the one fixed line ever typed, for a seat whose kind cannot be woken by a hook,
//   typed once per batch of queued messages, never over a draft or a dialog;
// - the exports: one MAILBOX.md line per message (the team scripts read it) and ORDERS.md with
//   the whole bodies (a kind with no prompt hook reads them there).
// Costs: the order check is two small file reads and one snapshot read; the nudge rule is O(1)
// over the queued ids it is given; an export is one locked append.

/// Decides whether a team message may carry the order header. Reads only the team store.
public enum VmuxTeamOrderCheck {
    /// The outcome, with the words for the sender when it is refused.
    public enum Verdict: Equatable, Sendable {
        /// The sender's pane is the recipient's parent or the team's lead; `sender` is its seat.
        case checked(sender: String)
        /// The message keeps the plain header; why, for the sender.
        case unchecked(String)
    }

    /// The store root that holds the team's pane records: the folder's parent when it holds
    /// `by-pane/` (a store team, possibly under a scratch `VMUX_TEAMS_DIR`), else `fallbackRoot`.
    public static func root(forTeamFolder folder: String?, fallbackRoot: String) -> String {
        guard let folder, folder.hasPrefix("/") else { return fallbackRoot }
        let parent = (VmuxTeamFolder.canonical(folder) as NSString).deletingLastPathComponent
        var isDirectory: ObjCBool = false
        let holds = FileManager.default.fileExists(atPath: parent + "/by-pane", isDirectory: &isDirectory) && isDirectory.boolValue
        return holds ? parent : fallbackRoot
    }

    /// The verdict for one message.
    /// - Parameters:
    ///   - senderStableID: The stable pane id of the sender's pane, proven by the app (nil when
    ///     no process above the sending command names a pane).
    ///   - recipientStableID: The stable pane id of the recipient's pane, from the app's tree.
    ///   - root: The store root holding `by-pane/`.
    /// The recipient's record names its team folder and its parent seat; the sender passes when
    /// its own record is in the same folder and names that parent seat, or when it is the
    /// team's recorded lead pane (snapshot `lead`). O(1) file reads.
    public static func decide(senderStableID: String?, recipientStableID: String?, root: String) -> Verdict {
        guard let senderStableID else { return .unchecked("no process above the sending command names a Vmux pane") }
        guard let recipientStableID,
              let recipient = VmuxTeamFolder.paneRecord(root: root, stableSurfaceID: recipientStableID) else {
            return .unchecked("the recipient's pane is in no team")
        }
        guard senderStableID.caseInsensitiveCompare(recipientStableID) != .orderedSame else {
            return .unchecked("the sender is the recipient")
        }
        let folder = VmuxTeamFolder.at(recipient.folder, root: root)
        if let lead = folder.readSnapshot()?.lead, lead.stableSurfaceID.caseInsensitiveCompare(senderStableID) == .orderedSame {
            return .checked(sender: lead.seat)
        }
        guard let sender = VmuxTeamFolder.paneRecord(root: root, stableSurfaceID: senderStableID),
              VmuxTeamFolder.canonical(sender.folder) == VmuxTeamFolder.canonical(recipient.folder) else {
            return .unchecked("the sender's pane is not in the recipient's team")
        }
        guard sender.seat == recipient.parent else {
            return .unchecked("the sender (\(sender.seat)) is neither \(recipient.seat)'s parent (\(recipient.parent)) nor the team's lead")
        }
        return .checked(sender: sender.seat)
    }
}

/// The one line ever typed into a seat's pane, and when to type it.
public enum VmuxTeamNudge {
    /// The fixed nudge line (DESIGN.md §1 App 3). Its prompt fires the drain hook, which hands
    /// the queued bodies to the agent; the line itself carries nothing.
    public static let line = "vmux: read your orders"

    /// The nudge line for a kind with no prompt hook: it names the file the orders are in.
    public static func line(ordersFile: String?) -> String {
        ordersFile.map { "\(line) in \($0)" } ?? line
    }

    /// Seat kinds that a hook can wake when idle (Claude's `inbox-wait`). Others need the nudge.
    public static let wakeableKinds: Set<String> = ["claude"]
    /// Seat kinds whose prompt hook drains the inbox (Claude and Codex `inbox-drain`, agy's
    /// PreInvocation `inbox-drain` since unit 8, which injects the bodies as a system message).
    /// Others read ORDERS.md.
    public static let drainingKinds: Set<String> = ["claude", "codex", "agy"]
    /// The agent kinds a seat row can name (`team open --kind`).
    public static let knownKinds: Set<String> = ["claude", "codex", "agy"]

    /// Whether a seat of this kind needs the nudge to be woken: a known kind no hook wakes. A
    /// row with no kind (the lead's `lead` row, `-`) is never nudged by a send (live check of
    /// unit 2, 00:10:29Z: a send to the lead tried and printed UNSUBMITTED).
    public static func needsNudge(kind: String) -> Bool {
        knownKinds.contains(kind) && !wakeableKinds.contains(kind)
    }
    /// Most Enter presses for one nudge (DESIGN.md G5): the first, then one more only when the
    /// box still holds exactly the line.
    public static let maximumPresses = 2
    /// How long a nudge waits for the agent's prompt event after a press, in seconds.
    public static let proofWait: TimeInterval = 30

    /// What to do before typing.
    public enum Step: Equatable, Sendable {
        /// Nothing waits for the seat: nothing is typed.
        case nothingQueued
        /// This batch was nudged already (its newest queued message is the one nudged for).
        case alreadyNudged(String)
        /// The box is not free: a person's draft or an open dialog. Nothing is typed.
        case held(String)
        /// Type the line and press Enter.
        case type
    }

    /// The step for a seat.
    /// - Parameters:
    ///   - queued: The ids of the seat's queued messages, oldest first.
    ///   - lastNudged: The newest queued id the last nudge was typed for, nil when none.
    ///   - box: The prompt box as the app reads it (`empty`, `draft`, `dialog`, ...), nil when
    ///     unknown.
    /// One nudge a batch: a later message makes a new batch. O(1).
    public static func decide(queued: [String], lastNudged: String?, box: String?) -> Step {
        guard let newest = queued.last else { return .nothingQueued }
        if newest == lastNudged { return .alreadyNudged(newest) }
        switch box {
        case "draft": return .held("draft")
        case "dialog": return .held("dialog")
        default: return .type
        }
    }

    /// Whether a second Enter may be pressed: only when the box still holds exactly the typed
    /// line (a draft of its length that the prompt row shows: the first press did not take)
    /// and fewer than ``maximumPresses`` were pressed.
    public static func pressAgain(presses: Int, box: String?, draftLength: Int?, typed: String, promptShowsLine: Bool) -> Bool {
        presses < maximumPresses && box == "draft" && draftLength == typed.count && promptShowsLine
    }
}

/// The read-only exports of a team message into a seat's folder.
public enum VmuxTeamExport {
    /// One MAILBOX.md line in the team scripts' format, `HH:MM:SSZ from SENDER | TEXT | PROOF`:
    /// the body on one line (line breaks become ` / `), the proof `-` when none.
    public static func mailboxLine(time: String, sender: String, body: String, proof: String = "-") -> String {
        let flat = body.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " / ")
        return "\(time) from \(sender) | \(flat) | \(proof)\n"
    }

    /// One ORDERS.md entry: a heading with the time, kind, sender and message id, then the body.
    public static func ordersEntry(stamp: String, kind: String, sender: String, id: String, body: String) -> String {
        "## \(stamp) \(kind) from \(sender) (message \(id))\n\(body)\n\n"
    }
}

extension VmuxTeamCallerProof {
    /// The processes from `pid` up to the app (or to the first without a parent), each with the
    /// pane ids of its own environment and its terminal. Only `CMUX_SURFACE_ID` and
    /// `CMUX_STABLE_SURFACE_ID` are kept from an environment: the rest holds secrets. Shared by
    /// the CLI (from its parent) and the app (from the socket peer's parent). O(depth) sysctl
    /// calls, a few ms.
    public static func ancestors(from pid: Int32, app: Int32?) -> [(ancestor: Ancestor, stable: String?)] {
        let surfaceKey = ClaudeAccountProcessIdentity.surfaceVariable
        let stableKey = "CMUX_STABLE_SURFACE_ID"
        var chain: [(ancestor: Ancestor, stable: String?)] = []
        var current = pid
        for _ in 0..<64 where current > 0 {
            guard let info = process(current) else { break }
            let environment = ClaudeAccountProcessIdentity.readArguments(of: current, keeping: [surfaceKey, stableKey])?.environment
            chain.append((Ancestor(pid: current, surface: environment?[surfaceKey], terminal: terminal(of: info)), environment?[stableKey]))
            if current == app || current == 1 { break }
            current = info.kp_eproc.e_ppid
        }
        return chain
    }

    /// The stable pane id named by the same process that proves the pane (the topmost one under
    /// the app that names a pane), nil when none does.
    public static func provenStableID(_ chain: [(ancestor: Ancestor, stable: String?)], app: Int32?) -> String? {
        guard let app, let top = chain.firstIndex(where: { $0.ancestor.pid == app }) else { return nil }
        return chain[..<top].last { $0.ancestor.surface != nil }?.stable.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// One process's parent of `pid`; nil when it is gone.
    public static func parent(of pid: Int32) -> Int32? {
        process(pid).map { $0.kp_eproc.e_ppid }
    }

    /// One process's kernel record; nil when it is gone.
    static func process(_ pid: Int32) -> kinfo_proc? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info
    }

    /// A process's controlling terminal (`ttys012`); nil when it has none.
    static func terminal(of info: kinfo_proc) -> String? {
        let device = info.kp_eproc.e_tdev
        guard device != -1, device != 0, let name = devname(device, S_IFCHR) else { return nil }
        return String(cString: name)
    }
}
