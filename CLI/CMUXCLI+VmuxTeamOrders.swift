import CMUXAgentLaunch
import CmuxAgentJournal
import Darwin
import Foundation

// MARK: - Team orders on the app's message journal (DESIGN.md §1 and §4 row 2, 6 Dec 2026)
//
// Owner, 6 Dec: no prompt typed into a window and left unsent, ever. So every team message
// (send, ask, a ledger hand-off, a stalled-unit notice) is one record in the app's durable
// agent message journal (F1), delivered by the recipient's own hooks: an idle Claude is woken
// by `inbox-wait`, any kind gets it with its next prompt (`inbox-drain`), Codex at Stop. The
// only typed thing is the nudge, the fixed line `vmux: read your orders`, for a seat whose
// kind no hook can wake: typed once a batch, never over a draft or a dialog, at most two Enter
// presses (VmuxTeamNudge). The message is exported read-only to the seat's MAILBOX.md (one
// line, the team scripts' format) and ORDERS.md (the whole body), and the scripts' read mark
// moves past the exported line so their sweep never types it again. "Sent" means the journal
// write landed (G6); the journal state (queued, delivered, read) is the one read mark.

/// One message posted to the journal: its id, the kind the app stored, and the order check.
struct VmuxTeamPosted {
    var id: String
    var kind: String
    var state: String
    /// `checked`, the reason an order was stored as a note, or nil for other kinds.
    var orderCheck: String?
    var seat: String
}

extension CMUXCLI {
    // MARK: send and ask

    /// `cmux team send <SEAT|lead|parent> <text> [--kind note|order|ask|blocked|stop] [--if-idle]
    /// [--wait [--timeout <s>]]`: one journal message to the seat, then its exports. The kind
    /// defaults to `order` when the caller opened the seat or leads the team, else `note`; the
    /// app keeps `order` and `stop` only for the recipient's parent or the lead (it says why
    /// otherwise). A seat whose kind no hook wakes is nudged when idle. Exit 0 once the journal
    /// write landed; `--if-idle` exits 3 (DEFERRED, the message queued) while the seat works;
    /// `--wait` waits for the delivery (a nudge after 20 s idle), then for the turn it started
    /// to end, exit 3 at `--timeout`. Costs one app round trip and two appends.
    func runVmuxTeamSendOrder(words: [String], args: [String], files: VmuxTeamFiles, client: SocketClient) {
        guard words.count >= 2, let given = words.first else { Self.vmuxTeamFail("?", "usage cmux team send <SEAT|lead|parent> <text> [--kind note|order|ask|blocked|stop]") }
        let text = words.dropFirst().joined(separator: " ")
        let seats = Self.vmuxTeamSeats(files)
        let caller = Self.vmuxTeamClaimedSeat(files)
        let seat = Self.vmuxTeamAddressee(given, caller: caller, seats: seats, files: files)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { Self.vmuxTeamFail(seat, "the text is empty; nothing sent") }
        let kind = optionValue(args, name: "--kind") ?? Self.vmuxTeamDefaultKind(to: seat, caller: caller, seats: seats, files: files)
        guard AgentMessageTeamKind.all.contains(kind) else { Self.vmuxTeamFail(seat, "--kind must be note, order, ask, blocked or stop") }
        let posted = vmuxTeamPost(to: seat, text: text, kind: kind, from: caller, files: files, client: client)
        print(Self.vmuxTeamSentLine(posted))
        fflush(stdout)
        guard let entry = Self.vmuxTeamEntry(seat, seats: seats, files: files) else { return }
        let surface = Self.vmuxTeamTarget(entry).surface.uppercased()
        let state = Self.vmuxTeamAppStates(client: client)[surface] ?? "stopped"
        if args.contains("--if-idle"), state == "working" || state == "needs-you" {
            print("\(VmuxTeamSeats.stamp()) DEFERRED \(seat): its turn has not ended (\(state)); message \(posted.id.prefix(8)) is queued for its next turn")
            fflush(stdout)
            Darwin.exit(3)
        }
        if VmuxTeamNudge.needsNudge(kind: entry.kind), state != "working" {
            let nudge = vmuxTeamNudge(seat: seat, files: files, client: client)
            print("\(VmuxTeamSeats.stamp()) \(nudge?.word ?? "BUSY") \(seat): \(nudge?.detail ?? "another delivery holds the seat")")
            fflush(stdout)
        }
        guard args.contains("--wait") else { return }
        vmuxTeamWaitForDelivery(posted, seat: seat, surface: surface, args: args, files: files, client: client)
    }

    /// `cmux team ask "<question, options, your pick>"`: an `ask` to the caller's parent (the
    /// lead when it has none), on the journal. Refused, exit 2, from a pane that holds no seat.
    func runVmuxTeamAsk(words: [String], args: [String], files: VmuxTeamFiles, client: SocketClient) throws {
        guard let caller = Self.vmuxTeamClaimedSeat(files) else {
            Self.vmuxTeamRefuse("ask: this pane holds no seat of the team (TEAM_SEAT unset, no pane record)")
        }
        let text = words.joined(separator: " ")
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { Self.vmuxTeamRefuse("ask: usage cmux team ask \"<question, options, your pick>\"") }
        let seats = Self.vmuxTeamSeats(files)
        let parent = Self.vmuxTeamAddressee("parent", caller: caller, seats: seats, files: files)
        let posted = vmuxTeamPost(to: parent, text: text, kind: AgentMessageTeamKind.ask, from: caller, files: files, client: client)
        print(Self.vmuxTeamSentLine(posted).replacingOccurrences(of: " SENT ", with: " ASKED "))
    }

    /// The seat a send goes to: `lead` is the team's lead, `parent` the caller's opener (else the
    /// lead), anything else a seat name. Fails (exit 1, nothing sent) when it has no folder.
    static func vmuxTeamAddressee(_ given: String, caller: String?, seats: [String: VmuxTeamSeat], files: VmuxTeamFiles) -> String {
        let lead = files.config.lead ?? files.store.readSnapshot()?.lead?.seat
        var seat = given
        if given == "lead" || (given == "parent" && (caller.flatMap { seats[$0]?.parent } ?? VmuxLedger.none) == VmuxLedger.none) {
            guard let lead else { vmuxTeamFail(given, "this team has no recorded lead; nothing sent") }
            seat = lead
        } else if given == "parent", let parent = caller.flatMap({ seats[$0]?.parent }) {
            seat = parent
        }
        guard FileManager.default.fileExists(atPath: files.seatFolder(seat)) || seat == lead else {
            vmuxTeamFail(seat, "no seat folder \(files.seatFolder(seat)); nothing sent")
        }
        return seat
    }

    /// `order` when the caller opened the seat or leads the team, else `note`.
    static func vmuxTeamDefaultKind(to seat: String, caller: String?, seats: [String: VmuxTeamSeat], files: VmuxTeamFiles) -> String {
        guard let caller else { return AgentMessageTeamKind.note }
        let lead = files.config.lead ?? files.store.readSnapshot()?.lead?.seat
        return seats[seat]?.parent == caller || caller == lead ? AgentMessageTeamKind.order : AgentMessageTeamKind.note
    }

    /// The registry entry of a seat, or the team's lead row for the lead.
    static func vmuxTeamEntry(_ seat: String, seats: [String: VmuxTeamSeat], files: VmuxTeamFiles) -> VmuxTeamSeat? {
        if let entry = seats[seat] { return entry }
        guard let lead = files.store.readSnapshot()?.lead, lead.seat == seat, lead.stableSurfaceID != VmuxLedger.none else { return nil }
        return lead
    }

    /// `HH:MM:SSZ SENT <seat>: message <id8> queued (order[; order header refused: why])`.
    static func vmuxTeamSentLine(_ posted: VmuxTeamPosted) -> String {
        let check: String
        switch posted.orderCheck {
        case nil: check = ""
        case "checked": check = "; sender pane checked"
        case let why?: check = "; sent as a note, the order header was refused: \(why)"
        }
        return "\(VmuxTeamSeats.stamp()) SENT \(posted.seat): message \(posted.id.prefix(8)) \(posted.state) (\(posted.kind)\(check))"
    }

    // MARK: Post and export

    /// Posts one message to the seat on the journal, then exports it to the seat's MAILBOX.md
    /// and ORDERS.md. Fails (exit 1, UNSENT) when the seat has no pane or the app refuses the
    /// write: nothing counts as sent before the journal holds it (G6).
    func vmuxTeamPost(to seat: String, text: String, kind: String, from: String?, files: VmuxTeamFiles, client: SocketClient, proof: String = "-") -> VmuxTeamPosted {
        guard let posted = vmuxTeamTryPost(to: seat, text: text, kind: kind, from: from, files: files, client: client, proof: proof) else {
            Self.vmuxTeamFail(seat, "\(vmuxTeamLastPostError); nothing sent")
        }
        return posted
    }

    /// The reason the last post failed, for the caller's line.
    var vmuxTeamLastPostError: String { Self.vmuxTeamPostError.value }

    /// As ``vmuxTeamPost(to:text:kind:from:files:client:proof:)``, nil on failure (the reason
    /// in ``vmuxTeamLastPostError``).
    func vmuxTeamTryPost(to seat: String, text: String, kind: String, from: String?, files: VmuxTeamFiles, client: SocketClient, proof: String = "-") -> VmuxTeamPosted? {
        guard let entry = Self.vmuxTeamEntry(seat, seats: Self.vmuxTeamSeats(files), files: files) else {
            Self.vmuxTeamPostError.value = "\(seat) is not an open seat of this team"
            return nil
        }
        let env = ProcessInfo.processInfo.environment
        var params: [String: Any] = [
            "target": Self.vmuxTeamTarget(entry).surface,
            "body": text,
            "from": from ?? VmuxLedger.none,
            "kind": kind,
            "team": files.folder,
        ]
        if let surface = env["CMUX_SURFACE_ID"], !surface.isEmpty { params["sender_surface_id"] = surface }
        if let workspace = env["CMUX_WORKSPACE_ID"], !workspace.isEmpty { params["sender_workspace_id"] = workspace }
        let payload: [String: Any]
        do {
            payload = try client.sendV2(method: "agent.message.send", params: params)
        } catch {
            Self.vmuxTeamPostError.value = "the app did not store it (\(Self.oneLine(error)))"
            return nil
        }
        guard let id = payload["id"] as? String else {
            Self.vmuxTeamPostError.value = "the app gave no message id"
            return nil
        }
        let posted = VmuxTeamPosted(id: id, kind: payload["kind"] as? String ?? kind, state: payload["state"] as? String ?? "queued", orderCheck: payload["order_check"] as? String, seat: seat)
        Self.vmuxTeamExport(posted, body: text, from: payload["sender_name"] as? String ?? from ?? VmuxLedger.none, proof: proof, files: files)
        return posted
    }

    /// Exports a posted message into the seat's folder: one MAILBOX.md line and one ORDERS.md
    /// entry. Under the seat's delivery lock (the scripts' `ping-locks/<SEAT>`): when nothing
    /// older waited in the mailbox, the scripts' read mark moves past the new line, because the
    /// journal delivers it; older lines the scripts wrote stay theirs to deliver.
    static func vmuxTeamExport(_ posted: VmuxTeamPosted, body: String, from: String, proof: String, files: VmuxTeamFiles) {
        let seat = posted.seat
        guard FileManager.default.fileExists(atPath: files.seatFolder(seat)) else { return }
        let stamp = VmuxTeamSeats.stamp()
        _ = vmuxTeamWithSeatLock(seat, files: files) {
            let before = vmuxTeamMailState(seat: seat, files: files)
            vmuxTeamAppend(VmuxTeamExport.mailboxLine(time: String(stamp.dropFirst(11)), sender: from, body: body, proof: proof), to: files.mailbox(seat))
            if before.pending == nil {
                let after = vmuxTeamMailState(seat: seat, files: files)
                vmuxTeamSaveCheckpoint(VmuxTeamMailbox.confirming(after.checkpoint, at: after.end, now: Int(Date().timeIntervalSince1970)), seat: seat, files: files)
            }
        }
        vmuxTeamAppend(VmuxTeamExport.ordersEntry(stamp: stamp, kind: posted.kind, sender: from, id: posted.id, body: body), to: files.seatFolder(seat) + "/ORDERS.md")
    }

    /// Tells a seat one line on the journal (a ledger hand-off, a stalled unit): posted as a
    /// note from `from`, then a nudge for a kind no hook wakes. Never types the text itself.
    /// When the journal cannot hold it (no pane recorded for the seat, messages off, an older
    /// app), the line goes to the seat's mailbox past its read mark instead, so a team run by
    /// the scripts delivers it their way: told, with `why` saying so. Not told when neither
    /// could be written.
    func vmuxTeamTell(_ seat: String, text: String, from: String, proof: String, files: VmuxTeamFiles, client: SocketClient) -> (told: Bool, why: String?) {
        guard vmuxTeamTryPost(to: seat, text: text, kind: AgentMessageTeamKind.note, from: from, files: files, client: client, proof: proof) != nil else {
            let line = VmuxTeamExport.mailboxLine(time: String(VmuxTeamSeats.stamp().dropFirst(11)), sender: from, body: text, proof: proof)
            let kept = FileManager.default.fileExists(atPath: files.seatFolder(seat)) && Self.vmuxTeamAppend(line, to: files.mailbox(seat))
            let why = vmuxTeamLastPostError
            Self.vmuxTeamAppend("\(VmuxTeamSeats.stamp()) \(kept ? "MAILBOX ONLY" : "NOT TOLD") \(seat): \(why)\n", to: files.wakeLog)
            return kept ? (true, "mailbox only: \(why)") : (false, why)
        }
        if let entry = Self.vmuxTeamSeats(files)[seat], VmuxTeamNudge.needsNudge(kind: entry.kind) {
            vmuxTeamWake(seat: seat, files: files, client: client)
        }
        return (true, nil)
    }

    // MARK: Journal reads

    /// The seat's messages in the journal with the given states, oldest first (recipient only).
    static func vmuxTeamMessages(to surface: String, states: [String], client: SocketClient) -> [[String: Any]]? {
        guard let payload = try? client.sendV2(method: "agent.message.list", params: ["surface": surface, "state": states, "limit": 1_000]) else { return nil }
        let rows = (payload["messages"] as? [[String: Any]]) ?? []
        return rows.filter { ($0["recipient_surface_id"] as? String)?.caseInsensitiveCompare(surface) == .orderedSame }.reversed()
    }

    /// Gate G3 on the journal (TEAM-REVIEW 7): why the seat may not close while a team message
    /// to it is queued or delivered but not read yet; nil when none, or when the app cannot say.
    static func vmuxTeamUnreadRefusal(seat: String, entry: VmuxTeamSeat, files: VmuxTeamFiles, client: SocketClient) -> String? {
        let surface = vmuxTeamTarget(entry).surface
        guard let rows = vmuxTeamMessages(to: surface, states: ["queued", "delivered"], client: client) else { return nil }
        let mine = rows.filter { ($0["team"] as? String).map(VmuxTeamFolder.canonical) == files.folder }
        guard let first = mine.first else { return nil }
        let id = String((first["id"] as? String ?? "?").prefix(8))
        return "\(seat) not closed: \(mine.count) team message(s) to it not read yet (first \(id), \(first["state"] as? String ?? "?")); wait for its next turn, or close --force"
    }

    /// `--wait`: waits for the message to leave `queued` (a nudge once the seat sat idle 20 s
    /// with it queued), then for the turn it started to end. Exit 3 at `--timeout` (600 s).
    func vmuxTeamWaitForDelivery(_ posted: VmuxTeamPosted, seat: String, surface: String, args: [String], files: VmuxTeamFiles, client: SocketClient) {
        let limit = Double(optionValue(args, name: "--timeout") ?? "") ?? 600
        let started = Date()
        var idleSince: Date?
        var nudged = false
        while Date().timeIntervalSince(started) < limit {
            let state = Self.vmuxTeamMessages(to: surface, states: ["queued", "delivered", "read", "failed"], client: client)?.first { $0["id"] as? String == posted.id }?["state"] as? String
            if let state, state != "queued" {
                print("\(VmuxTeamSeats.stamp()) \(state.uppercased()) \(seat): message \(posted.id.prefix(8)) after \(Int(Date().timeIntervalSince(started))) s")
                fflush(stdout)
                vmuxTeamWaitForTurn(seat: seat, surface: surface, limit: limit - Date().timeIntervalSince(started), client: client)
                return
            }
            let app = Self.vmuxTeamAppStates(client: client)[surface] ?? "stopped"
            idleSince = app == "working" ? nil : (idleSince ?? Date())
            if !nudged, let idleSince, Date().timeIntervalSince(idleSince) >= 20 {
                nudged = true
                let nudge = vmuxTeamNudge(seat: seat, files: files, client: client)
                print("\(VmuxTeamSeats.stamp()) \(nudge?.word ?? "BUSY") \(seat): \(nudge?.detail ?? "another delivery holds the seat")")
                fflush(stdout)
            }
            Thread.sleep(forTimeInterval: 1)
        }
        print("\(VmuxTeamSeats.stamp()) STILL QUEUED \(seat): message \(posted.id.prefix(8)) after \(Int(limit)) s")
        fflush(stdout)
        Darwin.exit(3)
    }

    /// Waits for the seat's turn to end (5 s of grace for a turn that ended before the first
    /// look); exit 3 at the limit.
    func vmuxTeamWaitForTurn(seat: String, surface: String, limit: Double, client: SocketClient) {
        let started = Date()
        var sawWorking = false
        while Date().timeIntervalSince(started) < max(limit, 0) {
            let state = Self.vmuxTeamAppStates(client: client)[surface] ?? "stopped"
            sawWorking = sawWorking || state == "working"
            if state != "working", sawWorking || Date().timeIntervalSince(started) > 5 {
                print("\(VmuxTeamSeats.stamp()) TURN ENDED \(seat): \(state) after \(Int(Date().timeIntervalSince(started))) s")
                return
            }
            Thread.sleep(forTimeInterval: 1)
        }
        print("\(VmuxTeamSeats.stamp()) STILL WORKING \(seat) after \(Int(limit)) s")
        fflush(stdout)
        Darwin.exit(3)
    }

    // MARK: Nudge

    /// `cmux team deliver <SEAT>` and the wake of a seat no hook can wake: under the seat's
    /// delivery lock, when messages wait for it in the journal and this batch was not nudged
    /// yet (`state/nudged/<SEAT>` holds the newest id nudged for), types the fixed nudge line
    /// once into an agent pane whose box is free, presses Enter, and waits for the agent's own
    /// prompt event; one more Enter only when the box still holds exactly the line; then
    /// WAKE-FAILED. A draft or a dialog: HELD, nothing typed. Nil when `wait` is false and
    /// another delivery holds the seat. The bodies come through the drain hook, never typed.
    func vmuxTeamNudge(seat: String, files: VmuxTeamFiles, client: SocketClient, wait: Bool = true) -> VmuxTeamDelivery? {
        guard let entry = Self.vmuxTeamSeats(files)[seat] else {
            return VmuxTeamDelivery(word: "UNSUBMITTED", detail: "not an open seat of this team", mark: 0)
        }
        return Self.vmuxTeamWithSeatLock(seat, files: files, wait: wait) { () -> VmuxTeamDelivery in
            let (workspace, surface) = Self.vmuxTeamTarget(entry)
            guard let queued = Self.vmuxTeamMessages(to: surface, states: ["queued"], client: client) else {
                return VmuxTeamDelivery(word: "UNSUBMITTED", detail: "the app did not list its messages; nothing typed", mark: 0)
            }
            let markPath = files.state + "/nudged/" + seat
            let lastNudged = ((try? String(contentsOfFile: markPath, encoding: .utf8)) ?? "").split(separator: "\t").first.map(String.init)
            let ids = queued.compactMap { $0["id"] as? String }
            // The box is read only when a nudge is due (one app round trip saved otherwise).
            var step = VmuxTeamNudge.decide(queued: ids, lastNudged: lastNudged, box: nil)
            if step == .type {
                let box = SubmitBoxReading(result: try? client.sendV2(method: "surface.input_state", params: ["workspace_id": workspace, "surface_id": surface]))
                step = VmuxTeamNudge.decide(queued: ids, lastNudged: lastNudged, box: box.state)
            }
            switch step {
            case .nothingQueued:
                return VmuxTeamDelivery(word: "NOTHING NEW", detail: "no message waits for it in the journal", mark: 0)
            case .alreadyNudged(let id):
                return VmuxTeamDelivery(word: "ALREADY NUDGED", detail: "message \(id.prefix(8)) was nudged for once; nothing typed", mark: 0)
            case .held(let why):
                Self.vmuxTeamAppend("\(VmuxTeamSeats.stamp()) HELD \(seat): \(why); \(ids.count) queued\n", to: files.wakeLog)
                return VmuxTeamDelivery(word: "HELD", detail: "\(why) in its box; nothing typed, \(ids.count) message(s) wait for its next prompt", mark: 0)
            case .type:
                break
            }
            let ordersFile = VmuxTeamNudge.drainingKinds.contains(entry.kind) ? nil : files.seatFolder(seat) + "/ORDERS.md"
            let line = VmuxTeamNudge.line(ordersFile: ordersFile)
            let outcome = vmuxTeamTypeNudge(line, workspace: workspace, surface: surface, handle: entry.surfaceRef, kind: entry.kind, client: client)
            Self.vmuxTeamPublish(Data("\(ids.last ?? "-")\t\(VmuxTeamSeats.stamp())\t\(outcome.word)\n".utf8), to: markPath)
            Self.vmuxTeamAppend("\(VmuxTeamSeats.stamp()) \(outcome.word) \(seat): \(outcome.detail)\n", to: files.wakeLog)
            return outcome
        }
    }

    /// Types the nudge line into one agent pane and proves it by the agent's prompt event: at
    /// most ``VmuxTeamNudge/maximumPresses`` Enter presses, each followed by up to
    /// ``VmuxTeamNudge/proofWait`` seconds of waiting. NUDGED, HELD (a draft appeared, or no
    /// agent runs there: nothing typed) or WAKE-FAILED. `kind` names the seat's hook store, the
    /// second proof (unit 8).
    func vmuxTeamTypeNudge(_ line: String, workspace: String, surface: String, handle: String, kind: String = "claude", client: SocketClient) -> VmuxTeamDelivery {
        let scan = ForegroundAgentScan.snapshot(appTerminals: appTerminalNames(client: client))
        let target = ["workspace_id": workspace, "surface_id": surface]
        let pane = preparedPane(params: target, handle: handle, scan: scan, client: client)
        guard pane.verdict.isAgent else { return VmuxTeamDelivery(word: "HELD", detail: "no agent runs in its pane \(handle); nothing typed", mark: 0) }
        do { try refuseOverDraftOrDialog(pane, kind: .text, command: "team deliver", client: client) } catch { return VmuxTeamDelivery(word: "HELD", detail: "\(Self.oneLine(error)); nothing typed", mark: 0) }
        var cursor: Int64?
        do { cursor = try readSubmitEvents(after: nil, client: client).latest } catch { cursor = nil }
        do {
            _ = try client.sendV2(method: "terminal.paste", params: target.merging(["text": line, "submit_key": "none"]) { _, new in new })
        } catch {
            return VmuxTeamDelivery(word: "WAKE-FAILED", detail: "the paste failed: \(Self.oneLine(error))", mark: 0)
        }
        Thread.sleep(forTimeInterval: GuaranteedSendTiming.enterDelay)
        var presses = 0
        while presses < VmuxTeamNudge.maximumPresses {
            let pressedAt = Date().timeIntervalSince1970
            _ = try? client.sendV2(method: "surface.send_key", params: target.merging(["key": "enter"]) { _, new in new })
            presses += 1
            if vmuxTeamAwaitPrompt(surface: surface, cursor: &cursor, client: client, kind: kind, since: pressedAt) {
                return VmuxTeamDelivery(word: "NUDGED", detail: "typed `\(line)` once, its prompt event came after \(presses) Enter", mark: 0)
            }
            let box = SubmitBoxReading(result: try? client.sendV2(method: "surface.input_state", params: target))
            let screen = (try? client.sendV2(method: "surface.read_text", params: target))?["text"] as? String ?? ""
            let shows = SubmitPressPolicy.promptRowHolds(head: SubmitPressPolicy.head(of: line), screen: screen)
            guard VmuxTeamNudge.pressAgain(presses: presses, box: box.state, draftLength: box.draftLength, typed: line, promptShowsLine: shows) else { break }
        }
        return VmuxTeamDelivery(word: "WAKE-FAILED", detail: "typed `\(line)` once and pressed Enter \(presses) time(s); no prompt event came", mark: 0)
    }

    /// Waits up to ``VmuxTeamNudge/proofWait`` seconds for the agent's own word that it took a
    /// prompt after the press: a prompt event of the pane on the app's bus after `cursor`
    /// (advancing it), or (unit 8) the pane's record in its kind's hook store written at or
    /// after `since` by a prompt hook (agy's PreInvocation, any kind's UserPromptSubmit) or as
    /// running. False when neither came. One bus read and one store read every 0.5 s.
    func vmuxTeamAwaitPrompt(surface: String, cursor: inout Int64?, client: SocketClient, kind: String = "claude", since: Double = 0) -> Bool {
        // CMUX_TEAM_NUDGE_WAIT_S shortens the wait for the tests only; the product waits 30 s.
        let wait = ProcessInfo.processInfo.environment["CMUX_TEAM_NUDGE_WAIT_S"].flatMap(Double.init) ?? VmuxTeamNudge.proofWait
        let deadline = Date().addingTimeInterval(wait)
        // A Claude pane is proven on the bus only, as before unit 8.
        let byRecord = kind != "claude" && since > 0
        while Date() < deadline {
            if let current = cursor, let read = try? readSubmitEvents(after: current, client: client) {
                if read.events.contains(where: { $0.surfaceID == surface.uppercased() }) { return true }
                cursor = max(current, read.latest)
            } else if !byRecord {
                return false
            }
            if byRecord, let record = vmuxTeamKindRecord(kind, surfaceId: surface), record.updatedAt >= since,
               ["UserPromptSubmit", "PreInvocation"].contains(record.hookEventName ?? "") || record.agentLifecycle == .running {
                return true
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return false
    }
}

extension CMUXCLI {
    /// The reason of the last failed post in this process (one CLI process, one command).
    final class VmuxTeamPostErrorBox: @unchecked Sendable {
        var value = "unknown error"
    }

    static let vmuxTeamPostError = VmuxTeamPostErrorBox()
}
