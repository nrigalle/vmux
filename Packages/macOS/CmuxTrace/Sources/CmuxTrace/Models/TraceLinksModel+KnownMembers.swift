public import Foundation

/// Which team a terminal or a conversation belongs, or belonged, to, from every team record the
/// app can read. A restored agent that any record names as a member's is marked as a team session
/// before it resumes; an agent no record names is left as it is.
extension TraceLinksModel {
    /// The files that name a team's members: the teams file and every copy beside it (earlier
    /// layouts, a set-aside unreadable file), the links file of the older format and its copies,
    /// and the history folder (one JSON Lines file per team).
    struct KnownMemberFiles: Sendable {
        let linksFile: URL?
        let olderFile: URL?
        let historyFolder: URL?

        /// The files, in no order; a missing folder adds nothing.
        var urls: [URL] {
            var found: [URL] = []
            for file in [linksFile, olderFile].compactMap({ $0 }) {
                let folder = file.deletingLastPathComponent()
                let base = file.deletingPathExtension().lastPathComponent
                let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
                // The file itself and its copies: "<base>.json", "<base>.<anything>.json".
                for name in names where name.hasSuffix(".json") && (name == base + ".json" || name.hasPrefix(base + ".")) {
                    found.append(folder.appendingPathComponent(name))
                }
            }
            if let historyFolder, let names = try? FileManager.default.contentsOfDirectory(atPath: historyFolder.path) {
                found += names.filter { $0.hasSuffix(".jsonl") }.map { historyFolder.appendingPathComponent($0) }
            }
            return found
        }
    }

    /// The team whose record names this terminal, or this conversation, as a member's, whether
    /// the team runs or ended and whether the member is still in it. Looks first in the teams and
    /// the history the model holds, then in the record files, read once and kept: terminals are
    /// restored before the history is read. Nil when no record names either.
    /// - Parameter session: The conversation's id as its agent resumes it, in any case.
    public func team(ofMemberPanel panelID: UUID, session: String?) -> UUID? {
        let keys = Self.memberKeys(panel: panelID, session: session)
        for team in links.reversed() + Array(history.values) {
            if team.members.contains(where: { !Self.memberKeys(of: $0).isDisjoint(with: keys) }) { return team.id }
        }
        if knownMembersOnDisk == nil { knownMembersOnDisk = Self.readKnownMembers(memberRecordFiles.urls) }
        return keys.lazy.compactMap { self.knownMembersOnDisk?[$0] }.first
    }

    /// Recognizes the CEO only from the seat field, including records loaded before history restore.
    public func isCEO(ofMemberPanel panelID: UUID, session: String?) -> Bool {
        guard let teamID = team(ofMemberPanel: panelID, session: session) else { return false }
        let keys = Self.memberKeys(panel: panelID, session: session)
        for team in links.reversed() + Array(history.values) where team.id == teamID {
            return team.members.contains { $0.panelID == team.ceo && !Self.memberKeys(of: $0).isDisjoint(with: keys) }
        }
        for team in readMemberTeamRecords() where team.id.flatMap(UUID.init(uuidString:)) == teamID {
            guard let ceo = team.ceo?.lowercased() else { continue }
            for member in (team.members ?? []).compactMap(\.value) where member.panelID?.lowercased() == ceo {
                let memberKeys = Set([member.panelID, member.sessionID?.nativeID, member.parking?.sessionID?.nativeID].compactMap { $0?.lowercased() })
                if !keys.isDisjoint(with: memberKeys) { return true }
            }
        }
        return false
    }

    /// Keeps the team's chosen provider mode even when its only record is on disk.
    public func launchRights(ofMemberPanel panelID: UUID, session: String?) -> SessionLinkRights? {
        guard let teamID = team(ofMemberPanel: panelID, session: session) else { return nil }
        if let team = (links.reversed() + Array(history.values)).first(where: { $0.id == teamID }) { return team.hirePermissions.rights }
        guard let team = readMemberTeamRecords().first(where: { $0.id.flatMap(UUID.init(uuidString:)) == teamID }) else { return nil }
        if let mode = team.launchMode.flatMap(SessionLinkHirePermissions.init(rawValue:)) { return mode.rights }
        let members = (team.members ?? []).compactMap(\.value)
        return members.contains { $0.rights == .withoutAsking } || !members.contains { $0.rights != nil } ? .withoutAsking : .asksFirst
    }

    /// Reads lenient seat records, preferring the current teams file over its older copies.
    private func readMemberTeamRecords() -> [KnownTeam] {
        let decoder = JSONDecoder()
        let urls = memberRecordFiles.urls.sorted { left, right in
            let current = memberRecordFiles.linksFile
            if left == current { return right != current }
            if right == current { return false }
            return left.path < right.path
        }
        return urls.flatMap { url -> [KnownTeam] in
            guard let data = try? Data(contentsOf: url) else { return [] }
            if url.pathExtension == "jsonl" {
                return data.split(separator: 0x0A).compactMap { (try? decoder.decode(KnownHistoryLine.self, from: Data($0)))?.team?.value }
            }
            if let bare = try? decoder.decode([Lenient<KnownTeam>].self, from: data) { return bare.compactMap(\.value) }
            return ((try? decoder.decode(KnownTeamsFile.self, from: data))?.links ?? []).compactMap(\.value)
        }
    }

    /// The keys a member is known by: its terminal and its conversations, lower case.
    private static func memberKeys(of member: SessionLinkMember) -> Set<String> {
        var keys: Set<String> = [member.panelID.uuidString.lowercased()]
        for session in [member.sessionID, member.parking?.sessionID].compactMap({ $0 }) { keys.insert(session.nativeID.lowercased()) }
        return keys
    }

    /// The keys a restored terminal is looked up by.
    private static func memberKeys(panel: UUID, session: String?) -> Set<String> {
        var keys: Set<String> = [panel.uuidString.lowercased()]
        if let session, !session.isEmpty { keys.insert(session.lowercased()) }
        return keys
    }

    /// Reads every member key the files name, with its team. Only the members' ids are decoded,
    /// each team and member on its own: one that cannot be read is skipped, never the rest of its
    /// file. A file that cannot be read adds nothing.
    nonisolated static func readKnownMembers(_ urls: [URL]) -> [String: UUID] {
        var known: [String: UUID] = [:]
        let decoder = JSONDecoder()
        func note(_ teams: [Lenient<KnownTeam>]) {
            for team in teams.compactMap(\.value) {
                guard let id = team.id.flatMap(UUID.init(uuidString:)) else { continue }
                for member in (team.members ?? []).compactMap(\.value) {
                    for key in [member.panelID, member.sessionID?.nativeID, member.parking?.sessionID?.nativeID].compactMap({ $0 }) where !key.isEmpty {
                        known[key.lowercased()] = id
                    }
                }
            }
        }
        for url in urls {
            guard let data = try? Data(contentsOf: url) else { continue }
            if url.pathExtension == "jsonl" {
                for line in data.split(separator: 0x0A) where !line.isEmpty {
                    if let team = (try? decoder.decode(KnownHistoryLine.self, from: Data(line)))?.team { note([team]) }
                }
            } else if let teams = try? decoder.decode([Lenient<KnownTeam>].self, from: data) {
                // A teams file is a bare list of teams, or a document with a "links" list.
                note(teams)
            } else if let file = try? decoder.decode(KnownTeamsFile.self, from: data) {
                note(file.links ?? [])
            }
        }
        return known
    }

    /// A value read when it can be, nil otherwise, so one bad entry spoils nothing else.
    struct Lenient<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: any Decoder) throws { value = try? Value(from: decoder) }
    }

    /// What a record file holds of its teams' members, and nothing else. Ids stay text and are
    /// checked by ``readKnownMembers(_:)``.
    struct KnownTeamsFile: Decodable { let links: [Lenient<KnownTeam>]? }
    struct KnownHistoryLine: Decodable { let team: Lenient<KnownTeam>? }
    /// A malformed seat or mode must never erase the members that still need protection.
    struct KnownTeam: Decodable {
        let id: String?
        let ceo: String?
        let launchMode: String?
        let members: [Lenient<KnownMember>]?

        /// Decodes each field independently so restore fails closed for damaged metadata.
        init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: Key.self)
            id = try? fields.decodeIfPresent(String.self, forKey: .id)
            ceo = try? fields.decodeIfPresent(String.self, forKey: .ceo)
            launchMode = try? fields.decodeIfPresent(String.self, forKey: .launchMode)
            members = try? fields.decodeIfPresent([Lenient<KnownMember>].self, forKey: .members)
        }
        private enum Key: String, CodingKey { case id, ceo, launchMode, members }
    }
    /// A member's ids, each read on its own: a field of another shape loses only that field.
    struct KnownMember: Decodable {
        let panelID: String?
        let sessionID: KnownSession?
        let parking: KnownParking?
        let rights: SessionLinkRights?
        init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: Key.self)
            panelID = try? fields.decodeIfPresent(String.self, forKey: .panelID)
            sessionID = try? fields.decodeIfPresent(KnownSession.self, forKey: .sessionID)
            parking = try? fields.decodeIfPresent(KnownParking.self, forKey: .parking)
            rights = try? fields.decodeIfPresent(SessionLinkRights.self, forKey: .rights)
        }
        private enum Key: String, CodingKey { case panelID, sessionID, parking, rights }
    }
    struct KnownParking: Decodable { let sessionID: KnownSession? }
    /// A conversation's id in either form ``SessionID`` reads: {provider, nativeID}, or one text
    /// with "codex:" before a Codex id.
    struct KnownSession: Decodable {
        let nativeID: String?
        init(from decoder: any Decoder) throws {
            if let text = try? decoder.singleValueContainer().decode(String.self) {
                nativeID = text.hasPrefix("codex:") ? String(text.dropFirst("codex:".count)) : text
            } else {
                nativeID = try? decoder.container(keyedBy: Key.self).decode(String.self, forKey: .nativeID)
            }
        }
        private enum Key: String, CodingKey { case nativeID }
    }
}
