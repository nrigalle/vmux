public import Foundation
public import Observation

/// App-wide knowledge about agent sessions: the priced index, pins, names, and where cmux ran each one.
///
/// ``start()`` restores the saved index, scans what changed, then follows transcript changes until
/// ``stop()``. All published state is value-typed and updated on the main actor; the reading itself
/// happens on the index actor.
@MainActor
@Observable
public final class TraceSessionsModel {
    /// Latest priced snapshot of every session.
    public private(set) var snapshot: SessionIndexSnapshot = .empty
    /// Pinned sessions.
    public private(set) var pins: Set<SessionID> = []
    /// Names given in the app.
    public private(set) var names: [SessionID: String] = [:]
    /// The local day "today" refers to; moves at midnight.
    public private(set) var today: LocalDay

    @ObservationIgnored private let index: SessionIndex
    @ObservationIgnored private let pinStore: SessionPinStore
    @ObservationIgnored private let nameStore: SessionNameStore
    @ObservationIgnored private let placementDirectory: AgentHookSessionDirectory
    @ObservationIgnored private let watcher: TranscriptChangeWatcher
    @ObservationIgnored private let rateCardFeed: RateCardFeed?
    @ObservationIgnored private let timeZone: TimeZone
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    /// Names given to sessions not yet reported on their terminal panel, by panel id.
    @ObservationIgnored private var pendingNames: [UUID: (name: String, since: Date)] = [:]
    private var sessionsByID: [SessionID: SessionSummary] = [:]
    private var sessionsByWorkspace: [UUID: [SessionID]] = [:]
    private var sessionBySurface: [UUID: SessionID] = [:]

    /// Creates a stopped model.
    /// - Parameters:
    ///   - index: The session index.
    ///   - pinStore: Shared pins.
    ///   - nameStore: Shared names.
    ///   - placementDirectory: cmux's record of which workspace ran which session.
    ///   - watcher: Transcript change signals.
    ///   - rateCardFeed: Source of price updates, nil to price with the bundled cards only.
    ///   - timeZone: Zone of "today"; must match the index configuration.
    ///   - now: Clock, injectable for tests.
    public init(
        index: SessionIndex,
        pinStore: SessionPinStore,
        nameStore: SessionNameStore,
        placementDirectory: AgentHookSessionDirectory,
        watcher: TranscriptChangeWatcher,
        rateCardFeed: RateCardFeed? = nil,
        timeZone: TimeZone,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.index = index
        self.pinStore = pinStore
        self.nameStore = nameStore
        self.placementDirectory = placementDirectory
        self.watcher = watcher
        self.rateCardFeed = rateCardFeed
        self.timeZone = timeZone
        self.now = now
        today = LocalDay(containing: now(), in: timeZone)
    }

    /// Starts reading and following transcripts; calling it again has no effect.
    public func start() {
        guard tasks.isEmpty else { return }
        let index = self.index
        let watcher = self.watcher
        tasks.append(Task { [weak self] in
            for await snapshot in await index.updates() {
                await self?.apply(snapshot)
            }
        })
        tasks.append(Task {
            await index.loadCache()
            await index.refresh()
            watcher.start()
            for await _ in watcher.changes {
                await index.refresh()
            }
        })
        tasks.append(Task { [weak self] in
            await self?.followMidnight()
        })
        if let rateCardFeed {
            tasks.append(Task { await Self.followPrices(from: rateCardFeed, into: index) })
        }
    }

    /// Stops following transcripts and saves the index.
    public func stop() {
        watcher.stop()
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        let index = self.index
        Task { try? await index.saveCache() }
    }

    /// The indexed session with this id.
    public func session(_ id: SessionID) -> SessionSummary? {
        sessionsByID[id]
    }

    /// Sessions cmux ran in a workspace, newest activity first.
    public func sessions(inWorkspace id: UUID) -> [SessionSummary] {
        (sessionsByWorkspace[id] ?? []).compactMap { sessionsByID[$0] }.sorted { $0.lastActivityAt > $1.lastActivityAt }
    }

    /// The latest session cmux saw in a terminal panel.
    public func session(onSurface id: UUID) -> SessionSummary? {
        sessionBySurface[id].flatMap { sessionsByID[$0] }
    }

    /// Reads what the session dashboard shows about a session, priced with the index's current rates.
    ///
    /// The transcript is read off the main actor, as it is on disk now; nothing is cached.
    /// - Parameter id: The session.
    /// - Returns: The detail, or nil when the session is not indexed.
    /// - Throws: ``JSONLReader/ReadError`` when the transcript cannot be read, and `CancellationError`
    ///   when the task is cancelled.
    public func detail(for id: SessionID) async throws -> SessionDetail? {
        guard let summary = sessionsByID[id] else { return nil }
        let cards = await index.rateCards
        return try await SessionDetailReader(claudeRateCard: cards.claude, openAIRateCard: cards.openAI).read(summary)
    }

    /// Reads the edits a session made to one file, oldest first, for the dashboard's Files tab.
    ///
    /// Read off the main actor when the file is chosen and dropped with the view; nothing is cached.
    /// - Parameters:
    ///   - id: The session.
    ///   - path: The file's absolute path, as the dashboard's file list gives it.
    /// - Returns: The file's recorded edits, or nil when the session is not indexed.
    /// - Throws: ``JSONLReader/ReadError`` when the transcript cannot be read, and `CancellationError`
    ///   when the task is cancelled.
    public func fileHistory(for id: SessionID, path: String) async throws -> SessionFileHistory? {
        guard let summary = sessionsByID[id] else { return nil }
        let cards = await index.rateCards
        return try await SessionDetailReader(claudeRateCard: cards.claude, openAIRateCard: cards.openAI).edits(ofFile: path, in: summary)
    }

    /// Spend recorded today across every session.
    public var todayCost: PricedCost {
        snapshot.cost(on: today)
    }

    /// Spend recorded today by sessions cmux ran in a workspace.
    public func todayCost(inWorkspace id: UUID) -> PricedCost {
        sessions(inWorkspace: id).reduce(into: PricedCost.zero) { total, session in
            total.add(session.usage.cost(on: today))
        }
    }

    /// Pins or unpins a session in the shared pins file.
    public func setPinned(_ pinned: Bool, for id: SessionID) async {
        if let updated = try? await pinStore.setPinned(pinned, for: id) { pins = updated }
    }

    /// Names a session in the shared names file; nil or blank restores its automatic title.
    public func rename(_ id: SessionID, to name: String?) async {
        if let updated = try? await nameStore.setName(name, for: id) { names = updated }
    }

    /// Names the session an agent is starting on a terminal panel, once cmux reports it there.
    ///
    /// For launches whose id the CLI picks (Codex). A name still waiting after
    /// ``pendingNameLifetime`` is dropped: the agent never started there.
    public func nameSession(onSurface surface: UUID, name: String) async {
        pendingNames[surface] = (name, now())
        await assignPendingNames()
    }

    /// Re-reads cmux's placement records, for when an agent just started in a terminal.
    public func refreshPlacements() async {
        apply(placements: await placementDirectory.placements())
        await assignPendingNames()
    }

    private func apply(_ newSnapshot: SessionIndexSnapshot) async {
        snapshot = newSnapshot
        sessionsByID = Dictionary(newSnapshot.sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let newPins = await pinStore.pinnedSessions()
        if newPins != pins { pins = newPins }
        let newNames = await nameStore.names()
        if newNames != names { names = newNames }
        apply(placements: await placementDirectory.placements())
        await assignPendingNames()
    }

    private func apply(placements: [SessionID: AgentSessionPlacement]) {
        var byWorkspace: [UUID: [SessionID]] = [:]
        var bySurface: [UUID: (session: SessionID, updatedAt: Date)] = [:]
        for placement in placements.values {
            byWorkspace[placement.workspaceID, default: []].append(placement.session)
            if let surface = placement.surfaceID {
                let updatedAt = placement.updatedAt ?? .distantPast
                if updatedAt >= (bySurface[surface]?.updatedAt ?? .distantPast) {
                    bySurface[surface] = (placement.session, updatedAt)
                }
            }
        }
        let surfaces = bySurface.mapValues(\.session)
        guard byWorkspace != sessionsByWorkspace || surfaces != sessionBySurface else { return }
        sessionsByWorkspace = byWorkspace
        sessionBySurface = surfaces
    }

    /// How long a name waits for its session to appear on its panel.
    private static let pendingNameLifetime: TimeInterval = 600

    /// Gives waiting names to the sessions now reported on their panels.
    private func assignPendingNames() async {
        guard !pendingNames.isEmpty else { return }
        let current = now()
        for (surface, pending) in pendingNames {
            if let session = sessionBySurface[surface] {
                pendingNames[surface] = nil
                await rename(session, to: pending.name)
            } else if current.timeIntervalSince(pending.since) > Self.pendingNameLifetime {
                pendingNames[surface] = nil
            }
        }
    }

    /// Prices with the stored cards, then checks the feed every six hours; the sleep is the schedule itself.
    private static func followPrices(from feed: RateCardFeed, into index: SessionIndex) async {
        let stored = await feed.cards()
        await index.setRateCards(claude: stored.claude, openAI: stored.openAI)
        while !Task.isCancelled {
            if await feed.refreshIfDue() {
                let cards = await feed.cards()
                await index.setRateCards(claude: cards.claude, openAI: cards.openAI)
            }
            do {
                try await Task.sleep(for: .seconds(6 * 3_600))
            } catch {
                return
            }
        }
    }

    /// Moves ``today`` at each local midnight; the sleep is the deadline itself, cancelled with the model.
    private func followMidnight() async {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        while !Task.isCancelled {
            let current = now()
            let midnight = calendar.nextDate(
                after: current,
                matching: DateComponents(hour: 0, minute: 0, second: 0),
                matchingPolicy: .nextTime
            ) ?? current.addingTimeInterval(3_600)
            do {
                try await Task.sleep(for: .seconds(max(1, midnight.timeIntervalSince(current))))
            } catch {
                return
            }
            today = LocalDay(containing: now(), in: timeZone)
        }
    }
}
