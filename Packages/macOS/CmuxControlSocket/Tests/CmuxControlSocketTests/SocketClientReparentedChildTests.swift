import CmuxControlSocket
import CmuxSettings
import Darwin
import Foundation
import Testing

/// Reproduces, with real processes, how a cmux-started hook child loses its
/// `cmuxOnly` admission.
///
/// The app replays a Codex hook through a short-lived CLI that starts a
/// transcript monitor (and, for a settled Stop, a `nohup` retry) and exits.
/// The child is reparented to launchd, and the listener re-checks ancestry on
/// every command line, so the child's next command is denied unless it
/// presents the capability cmux exports into the processes it starts.
@Suite("cmuxOnly admission of a reparented hook child", .serialized)
struct SocketClientReparentedChildTests {
    private let transport = SocketTransport()
    private let authorization = SocketClientAuthorization()
    private let authority = SocketClientCapabilityAuthority(
        secret: Data(repeating: 0xC3, count: SocketClientCapabilityAuthority.secureByteCount),
        audience: "com.cmuxterm.test.reparented"
    )

    /// One live `sh` (the stand-in delivery CLI) and its background child
    /// (the stand-in monitor). The `sh` exits when its stdin closes.
    private struct DeliveryTree {
        let parent: Process
        let parentInput: Pipe
        let childPID: pid_t
    }

    /// Starts `sh`, which backgrounds a long `sleep`, prints its pid and waits
    /// on stdin, so the child is a descendant of this test process until the
    /// test releases the parent.
    private func startDeliveryTree() throws -> DeliveryTree {
        let parent = Process()
        let input = Pipe()
        let output = Pipe()
        parent.executableURL = URL(fileURLWithPath: "/bin/sh")
        parent.arguments = ["-c", "sleep 60 </dev/null >/dev/null 2>&1 & echo $!; read _"]
        parent.standardInput = input
        parent.standardOutput = output
        parent.standardError = FileHandle.nullDevice
        try parent.run()
        var line = Data()
        while !line.contains(0x0A) {
            let chunk = output.fileHandleForReading.availableData
            guard !chunk.isEmpty else { break }
            line.append(chunk)
        }
        let text = String(decoding: line, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let childPID = try #require(pid_t(text))
        return DeliveryTree(parent: parent, parentInput: input, childPID: childPID)
    }

    /// Lets the stand-in delivery CLI exit and waits until the kernel has
    /// reparented its child (bounded: 5 s).
    private func releaseParent(of tree: DeliveryTree) {
        try? tree.parentInput.fileHandleForWriting.close()
        tree.parent.waitUntilExit()
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, parentPID(of: tree.childPID) == tree.parent.processIdentifier {
            usleep(10_000)
        }
    }

    /// Reads a process's parent pid from the kernel, or -1.
    private func parentPID(of pid: pid_t) -> pid_t {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return -1 }
        return info.kp_eproc.e_ppid
    }

    /// The listener's per-command decision for this test process as "cmux".
    private func admitted(_ line: String, from pid: pid_t) -> String? {
        authorization.authorizedCommand(
            line,
            accessMode: .cmuxOnly,
            peerProcessID: pid,
            peerHasSameUID: true,
            capabilityAuthority: authority,
            isDescendant: { transport.isProcessDescendant($0, of: getpid()) }
        )
    }

    @Test("A child admitted while its parent lives is denied after the parent exits")
    func childLosesAdmissionWhenParentExits() throws {
        let tree = try startDeliveryTree()
        defer { kill(tree.childPID, SIGKILL) }
        let command = #"{"id":"1","method":"surface.list","params":{}}"#

        #expect(transport.isProcessDescendant(tree.childPID, of: getpid()))
        #expect(admitted(command, from: tree.childPID) == command)

        releaseParent(of: tree)
        #expect(parentPID(of: tree.childPID) == 1, "the monitor stand-in is now launchd's child")
        #expect(!transport.isProcessDescendant(tree.childPID, of: getpid()))
        // The listener answers this with the "Access denied" line and closes
        // the connection; the client's next write then fails with EPIPE.
        #expect(admitted(command, from: tree.childPID) == nil)
    }

    @Test("An inherited cmux capability keeps the reparented child admitted")
    func inheritedCapabilityKeepsReparentedChildAdmitted() throws {
        let tree = try startDeliveryTree()
        defer { kill(tree.childPID, SIGKILL) }
        releaseParent(of: tree)
        try #require(!transport.isProcessDescendant(tree.childPID, of: getpid()))

        let envelope = try #require(SocketClientCapabilityEnvelope(capability: authority.issueCapability()))
        let command = "agent_journal_append {}"
        #expect(admitted(envelope.wrap(command), from: tree.childPID) == command)

        // Control: a capability from another app variant is still refused.
        let foreign = SocketClientCapabilityAuthority(
            secret: Data(repeating: 0x11, count: SocketClientCapabilityAuthority.secureByteCount),
            audience: "com.cmuxterm.test.other"
        )
        let foreignEnvelope = try #require(SocketClientCapabilityEnvelope(capability: foreign.issueCapability()))
        #expect(admitted(foreignEnvelope.wrap(command), from: tree.childPID) == nil)
    }
}
