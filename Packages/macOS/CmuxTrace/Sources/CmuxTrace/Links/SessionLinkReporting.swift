public import Foundation

/// A member with its place in the team, as the reporting lines work out.
public struct SessionLinkReportingLine: Sendable, Hashable, Identifiable {
    public let member: SessionLinkMember
    /// The member it reports to, nil when it reports to the person.
    public let supervisor: UUID?
    /// How many members stand above it in its line: 0 for one that reports to the person. It
    /// follows the line alone, never the member's rank.
    public let depth: Int

    public var id: UUID { member.panelID }
}

/// Fixed reporting and message rights shared by CLI, MCP and the hub.
extension SessionLink {
    public var seatedCEO: UUID? { seated(ceo) }
    public var seatedCTO: UUID? { seated(cto) }
    /// Resolves a fixed role, with saved seat identities taking precedence.
    public func level(of member: SessionLinkMember) -> SessionLinkRole {
        if member.panelID == ceo { return .ceo }
        if member.panelID == cto { return .cto }
        return member.rank ?? .worker
    }

    /// Resolves only the fixed parent for this role.
    public func supervisor(of panelID: UUID) -> UUID? {
        guard let member = currentMember(inPanel: panelID) else { return nil }
        switch level(of: member) {
        case .ceo: return nil
        case .cto: return seatedCEO
        case .technicalLead: return seatedCTO
        case .worker:
            return member.supervisor.flatMap { parent in
                guard let lead = currentMember(inPanel: parent), level(of: lead) == .technicalLead else { return nil }
                return parent
            }
        }
    }

    /// Resolves the parent for a hire before it joins, or for a member that left the team (the
    /// one its level reported to).
    public func reportsTo(_ member: SessionLinkMember) -> UUID? {
        switch level(of: member) {
        case .ceo: nil
        case .cto: seatedCEO
        case .technicalLead: seatedCTO
        case .worker: member.supervisor
        }
    }

    /// Allows only the adjacent pairs in the four-role hierarchy.
    public func mayWrite(from sender: UUID, to recipient: UUID) -> Bool {
        guard sender != recipient, let from = currentMember(inPanel: sender), let to = currentMember(inPanel: recipient) else { return false }
        switch (level(of: from), level(of: to)) {
        case (.ceo, .cto), (.cto, .ceo): return sender == ceo || recipient == ceo
        case (.cto, .technicalLead): return sender == cto
        case (.technicalLead, .cto): return recipient == cto
        case (.technicalLead, .worker): return to.supervisor == sender
        case (.worker, .technicalLead): return from.supervisor == recipient
        default: return false
        }
    }

    /// Names the allowed recipients of a refused message.
    func writeInstead(of sender: UUID) -> [String] {
        currentMembers.filter { mayWrite(from: sender, to: $0.panelID) }.map(\.name)
    }

    /// The two board members, in their display order.
    public var leads: [SessionLinkMember] {
        [seatedCEO, seatedCTO].compactMap { $0 }.compactMap { currentMember(inPanel: $0) }
    }

    /// Whether this member holds either fixed board role.
    public func isLead(_ member: SessionLinkMember) -> Bool { seat(of: member.panelID) != nil }

    /// The roster ordered by fixed role, without hiding legacy orphaned workers.
    public var reportingLines: [SessionLinkReportingLine] {
        let current = currentMembers
        func line(_ member: SessionLinkMember, depth: Int) -> SessionLinkReportingLine {
            SessionLinkReportingLine(member: member, supervisor: supervisor(of: member.panelID), depth: depth)
        }
        var lines = current.filter { level(of: $0) == .ceo }.map { line($0, depth: 0) }
        lines += current.filter { level(of: $0) == .cto }.map { line($0, depth: 1) }
        for lead in current where level(of: lead) == .technicalLead {
            lines.append(line(lead, depth: 2))
            lines += current.filter { level(of: $0) == .worker && supervisor(of: $0.panelID) == lead.panelID }.map { line($0, depth: 3) }
        }
        lines += current.filter { level(of: $0) == .worker && supervisor(of: $0.panelID) == nil }.map { line($0, depth: 3) }
        return lines
    }
}
