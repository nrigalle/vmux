public import Foundation

/// The "not moving" alert of each workspace: raised once when no agent of
/// its teams has run a turn for ``delay``, cleared as soon as one runs again. It replaces the
/// members' turn-end notifications. Only the decision lives here: the app posts and clears the
/// notification.
public struct SessionLinkNotMovingAlerts: Sendable, Equatable {
    /// How long a workspace must stay not moving before its alert, in seconds: long enough for a
    /// message just typed to start its recipient's turn.
    public var delay: TimeInterval
    /// Since when each workspace has been not moving, without a break.
    private var idleSince: [UUID: Date] = [:]
    /// The workspaces whose alert is up.
    public private(set) var raised: Set<UUID> = []

    public init(delay: TimeInterval = 60) {
        self.delay = delay
    }

    /// Each workspace's verdict for one look: true when every active team there is not moving
    /// (``SessionLink/isNotMoving(sight:)``). A team with no member on it says nothing; a
    /// workspace with no such team is absent.
    public static func verdicts(of links: [SessionLink], sight: (UUID) -> SessionLinkMemberSight?) -> [UUID: Bool] {
        var verdicts: [UUID: Bool] = [:]
        for link in links where link.isActive && link.currentMembers.contains(where: { $0.parking == nil }) {
            verdicts[link.workspaceID] = (verdicts[link.workspaceID] ?? true) && link.isNotMoving(sight: sight)
        }
        return verdicts
    }

    /// Takes one look's verdicts and answers which alerts to raise and which to clear, each once.
    /// A workspace absent from `notMoving` has no active team any more: its alert clears too.
    public mutating func update(notMoving: [UUID: Bool], now: Date) -> (raise: [UUID], clear: [UUID]) {
        var raise: [UUID] = []
        for (workspace, still) in notMoving where still {
            let since = idleSince[workspace] ?? now
            idleSince[workspace] = since
            if now.timeIntervalSince(since) >= delay, raised.insert(workspace).inserted { raise.append(workspace) }
        }
        var clear: [UUID] = []
        for workspace in Set(idleSince.keys).union(raised) where notMoving[workspace] != true {
            idleSince[workspace] = nil
            if raised.remove(workspace) != nil { clear.append(workspace) }
        }
        return (raise.sorted { $0.uuidString < $1.uuidString }, clear.sorted { $0.uuidString < $1.uuidString })
    }
}

extension SessionLink {
    /// Whether the team is not moving: it runs, starts no hire, has members on it, and none of
    /// them runs a turn. Waiting on the person, stopped on an error, gone or not looked at yet all
    /// count as not running: unknown is never working.
    public func isNotMoving(sight: (UUID) -> SessionLinkMemberSight?) -> Bool {
        guard isActive, hiresBeingStarted.isEmpty else { return false }
        let members = currentMembers.filter { $0.parking == nil }
        return !members.isEmpty && !members.contains { sight($0.panelID)?.turn == .working }
    }
}
