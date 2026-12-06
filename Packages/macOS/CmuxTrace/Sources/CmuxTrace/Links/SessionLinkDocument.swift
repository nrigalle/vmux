import Foundation

/// The links file: the links with the version of the layout they are written in.
///
/// Version 1 was a bare list of links (September 2026). Version 2 wraps the list so the layout
/// can change again and be recognised. Version 3 is the hub's: links carry their CEO and read
/// marks, members the rules they were told, who they report to and their level, messages their
/// post, its audience, the text typed, the rules it held and where to look for its receipt.
/// Version 4 is hiring's (6 October 2026): links carry the hires being started and what hires
/// may start with, members their color, when they were hired and when they left, what they
/// run and the request that hired them, messages the event they stand for, reports the
/// person's decisions. Version 5 (the same day) adds the failed hires that were put away,
/// whose requests stay used. Version 6 (the same day) adds the version of the person's
/// working rules each member was told and each text of the app holds, and the person's
/// refusal of a report. Version 7 (the same day) is the startup's: the CTO's seat, the plan
/// the person approved, the leave to hire workers, each hire's reason and the agreements it
/// needs, and the tasks tracked apart from sessions. Version 8 (7 October, the second lead's
/// turn 54) carries what waves G to J added while the number stayed 7: plans with steps, step
/// records and missed-update incidents, reviews and results of tasks, pauses, the person's name
/// and aliases, updates in reports and the person's messages they cite. A layout-7 file loads as
/// it is; an older layout-7 writer would drop those fields, so they come with layout 8. Version 9
/// (7 October, wave L) adds each team's project name. Version 10 (7 October, wave M) is the simple
/// design: plans, reports, steps, progress, tasks and their reviews are no longer saved (an earlier
/// file's are not read: their messages keep their text), messages carry tags, teams carry staffing
/// proposals, drafts a version. Version 11 (8 October, turn 68) adds the task a tagged answer
/// links to, who proposed a staffing, and a worker's exact place. Version 12 (8 October, wave N)
/// adds the draft version a draft's post shows, whole, and the provider a staffing place names.
/// Version 13 (8 October, items 51 and 52) adds the tags block, ask and answer, which an earlier build
/// cannot read. Version 14 (8 October, item 56) stops saving message tags and task references;
/// earlier fields are ignored when read. Version 15 writes the explicit team launch mode;
/// permission inference, individual holds and parking plans are read and ignored.
/// Older versions load with those empty,
/// each member with its place as its color; what they show of the working rules and of the
/// approved plan is read from their texts, see
/// ``SessionLink/readingWorkingRulesOfAnEarlierLayout()``. No seat is guessed. A file from a later version than
/// a build knows is not decoded by it: read as an older one and saved again, it would lose
/// what it holds, which is why the hub's fields came with a new number. A field added to
/// what is saved comes with the next number, for the same reason.
struct SessionLinkDocument: Codable, Sendable {
    /// The version this build writes.
    static let currentVersion = 16

    /// What decoding throws for a file written in a later layout than this build knows.
    struct LaterVersion: Error, Sendable, Hashable {
        /// The version the file says it is written in.
        let version: Int
    }

    var version: Int
    var links: [SessionLink]

    init(links: [SessionLink]) {
        version = Self.currentVersion
        self.links = links
    }

    private enum CodingKeys: String, CodingKey {
        case version, links
    }

    init(from decoder: any Decoder) throws {
        // Version 1: the file is the list itself. It came before hiring, so no text of it holds
        // working rules.
        if let legacy = try? decoder.singleValueContainer().decode([SessionLink].self) {
            version = 1
            links = legacy
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        // The number alone stops it, before any link is read: its links may well decode.
        guard version <= Self.currentVersion else { throw LaterVersion(version: version) }
        var links = try container.decode([SessionLink].self, forKey: .links)
        // Before layout 6, what members were told of the working rules was kept nowhere.
        if version < 6 { links = links.map { $0 } }
        self.links = links
    }
}

/// What became of the file earlier builds wrote, written down beside this build's own file
/// the first time that file is written. While the record is there the older file is never read
/// again: its teams were moved in once, and read a second time they would put back in line
/// messages that were typed since. The record outlives a relaunch, a change of the older file
/// and the loss of this build's file.
struct SessionLinkOlderFileRecord: Codable, Sendable, Hashable {
    /// What was done with the older file.
    enum Outcome: String, Codable, Sendable {
        /// Its teams were moved into this build's file.
        case moved
        /// It was there and could not be read: it was left as it is.
        case unreadable
        /// There was none.
        case absent
        /// This build's file was there before any record was kept: what was taken then is
        /// not known.
        case unrecorded
    }

    var outcome: Outcome
    /// The older file's name.
    var olderFile: String
    /// How many teams were moved in; 0 for every other outcome.
    var teams: Int
    /// When this build's file was first written, or first found without a record.
    var settledAt: Date
    /// What the record is for, in words for whoever finds the file.
    var note = "The older file was dealt with once. While this record is there, it is not read again."
}

/// Reads and writes the links file.
struct SessionLinkFile: Sendable {
    /// What reading the file gave.
    enum Loaded: Sendable {
        /// No file yet.
        case missing
        /// The links, and the version of the layout they were written in.
        case links([SessionLink], version: Int)
        /// A later build wrote the file, in the layout of this version. It is left where it is,
        /// untouched and uncopied: nothing may be saved over it.
        case laterVersion(Int)
        /// The file is there but cannot be read as links: it is damaged. ``load(now:)`` copies
        /// it to `backup` so the next save does not destroy it; nil when it could not be
        /// copied, and from ``read()``, which copies nothing.
        case unreadable(backup: URL?)
    }

    let url: URL

    /// Reads the links and touches nothing, neither the file nor its folder: all the file
    /// earlier builds wrote ever gets, and the first step of ``load(now:)``. A file that is
    /// there but cannot be read is unreadable, never missing.
    func read() -> Loaded {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        if let data = try? Data(contentsOf: url) {
            do {
                let document = try JSONDecoder().decode(SessionLinkDocument.self, from: data)
                return .links(document.links, version: document.version)
            } catch let later as SessionLinkDocument.LaterVersion {
                return .laterVersion(later.version)
            } catch {
                // Damaged: unreadable below, like a file that cannot be opened at all.
            }
        }
        return .unreadable(backup: nil)
    }

    /// Reads the links of this build's own file, setting a damaged one aside under a dated
    /// name: taken for missing, the next save would write over it.
    func load(now: Date = Date()) -> Loaded {
        let content = read()
        guard case .unreadable = content else { return content }
        return .unreadable(backup: try? copyAside(as: "unreadable", now: now))
    }

    /// Where the record of what became of the older file is kept: `teams.older-file.json`
    /// for `teams.json`.
    var olderFileRecordURL: URL {
        url.deletingPathExtension().appendingPathExtension("older-file.json")
    }

    /// Whether what became of the older file was written down: it is then never read again.
    /// Only a file counts; a folder under that name is no record.
    var hasOlderFileRecord: Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: olderFileRecordURL.path, isDirectory: &isFolder) && !isFolder.boolValue
    }

    /// Writes the record of the older file, atomically. Its date is written as text, for
    /// whoever opens the file.
    func keep(_ record: SessionLinkOlderFileRecord) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        var data = try encoder.encode(record)
        data.append(0x0A)
        try data.write(to: olderFileRecordURL, options: .atomic)
    }

    /// Copies the file beside itself under a name that says what it is and when it was set
    /// aside: `links.<label>-<seconds since 1970>.json` for `links.json`. A copy never replaces
    /// a file that already has that name.
    /// - Returns: Where the copy is.
    @discardableResult
    func copyAside(as label: String, now: Date) throws -> URL {
        let copy = url.deletingPathExtension().appendingPathExtension("\(label)-\(Int(now.timeIntervalSince1970)).json")
        try FileManager.default.copyItem(at: url, to: copy)
        return copy
    }

    /// Keeps a copy of this build's own file as an earlier build wrote it, in the layout of
    /// `version`, before the first save in this build's layout replaces it: the builds that
    /// wrote it cannot read the new layout. That is the case of a change of layout in place;
    /// the file of the builds before the teams had a file of their own is never replaced, so
    /// it needs no copy. A file that is no longer there leaves nothing to keep.
    func keepOlderLayout(_ version: Int, now: Date) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try copyAside(as: "v\(version)", now: now)
    }

    /// Replaces the file atomically with the links in the current layout.
    func save(_ links: [SessionLink]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(SessionLinkDocument(links: links))
        data.append(0x0A)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
