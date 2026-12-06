import Foundation

/// One line of a team's history file (JSON Lines): the team as it stood, without its log and
/// read marks, or one entry of its log once it was settled. Lines are only ever appended; a
/// later line about the same team, or about the same entry, wins.
struct SessionLinkHistoryLine: Codable, Sendable {
    /// The team without its log: its members, seats, name and state.
    var team: SessionLink?
    /// One entry of its log.
    var message: SessionLinkMessage?

    /// What a team's line holds of it: everything but its log and the person's read marks,
    /// which change at every message and every open and say nothing of the team.
    static func header(of team: SessionLink) -> SessionLink {
        var header = team
        header.log = []
        header.ownerRead = [:]
        return header
    }
}
