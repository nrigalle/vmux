import Foundation

/// Keeps an up-to-date, priced index of every Claude Code and Codex session on disk.
///
/// A refresh lists transcripts, compares each file's stamp with the one it was read at, and folds only
/// the bytes appended since (whole files when rewritten). Reads run off the actor, a few files at a time,
/// most recently modified first. The fold states persist between launches, so a relaunch reads nothing
/// that did not change. Observers receive snapshots through ``updates()``.
///
/// ```swift
/// let index = SessionIndex(configuration: .standard(environment: env, homeDirectory: home, timeZone: .current, cacheURL: cache))
/// await index.loadCache()
/// await index.refresh()
/// for await snapshot in await index.updates() { render(snapshot.sessions) }
/// ```
public actor SessionIndex {
    let configuration: SessionIndexConfiguration
    let discovery = TranscriptDiscovery()
    let scanner = IncrementalFileScanner()
    let maxConcurrentScans: Int
    private let cacheStore: SessionIndexCacheStore?
    private var builder: SessionSnapshotBuilder
    private var claudeRateCard: ClaudeRateCard
    private var openAIRateCard: OpenAIRateCard

    var claude: [String: ClaudeIndexEntry] = [:]
    var codex: [String: IndexedFile<CodexRolloutState>] = [:]
    var codexThreadNames: [String: String] = [:]
    var codexThreadNamesStamp: FileStamp?
    var hasCompletedFullScan = false

    private var latest = SessionIndexSnapshot.empty
    private var observers: [UUID: AsyncStream<SessionIndexSnapshot>.Continuation] = [:]
    private var lastPublish: ContinuousClock.Instant?
    private var isRefreshing = false
    private var needsAnotherPass = false
    private var hasUnsavedChanges = false
    private var lastSave: ContinuousClock.Instant?

    /// Creates an index; nothing is read until ``loadCache()`` or ``refresh()``.
    /// - Parameters:
    ///   - configuration: Transcript locations, time zone and cache file.
    ///   - claudeRateCard: Rates for Claude usage.
    ///   - openAIRateCard: Rates for Codex usage.
    ///   - maxConcurrentScans: Files read at the same time.
    public init(
        configuration: SessionIndexConfiguration,
        claudeRateCard: ClaudeRateCard = .published,
        openAIRateCard: OpenAIRateCard = .published,
        maxConcurrentScans: Int = 4
    ) {
        self.configuration = configuration
        self.maxConcurrentScans = max(1, maxConcurrentScans)
        cacheStore = configuration.cacheURL.map(SessionIndexCacheStore.init(url:))
        self.claudeRateCard = claudeRateCard
        self.openAIRateCard = openAIRateCard
        builder = SessionSnapshotBuilder(
            claudeCalculator: ClaudeCostCalculator(rateCard: claudeRateCard),
            openAICalculator: OpenAICostCalculator(rateCard: openAIRateCard),
            timeZone: configuration.timeZone
        )
    }

    /// The latest published snapshot.
    public var snapshot: SessionIndexSnapshot { latest }

    /// The rate cards snapshots are priced with, for readers that must price the same way.
    public var rateCards: (claude: ClaudeRateCard, openAI: OpenAIRateCard) {
        (claudeRateCard, openAIRateCard)
    }

    /// Snapshots as they are published, starting with the current one; only the newest is buffered.
    public func updates() -> AsyncStream<SessionIndexSnapshot> {
        let (stream, continuation) = AsyncStream<SessionIndexSnapshot>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        observers[id] = continuation
        continuation.yield(latest)
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeObserver(id) }
        }
        return stream
    }

    /// Restores the fold states saved by a previous launch and publishes them.
    public func loadCache() {
        guard let cache = cacheStore?.load(timeZone: configuration.timeZone) else { return }
        claude = cache.claude
        codex = cache.codex
        codexThreadNames = cache.codexThreadNames
        codexThreadNamesStamp = cache.codexThreadNamesStamp
        publish(force: true)
    }

    /// Lists transcripts and folds every change since the last pass.
    ///
    /// Calls made while a pass runs are merged into one extra pass after it.
    public func refresh() async {
        if isRefreshing {
            needsAnotherPass = true
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }
        repeat {
            needsAnotherPass = false
            let changed = await performPass()
            hasCompletedFullScan = true
            publish(force: changed || latest.isComplete == false)
        } while needsAnotherPass
        saveIfDue()
    }

    /// Re-prices everything with new rate cards; no transcript is read again.
    public func setRateCards(claude claudeRateCard: ClaudeRateCard, openAI openAIRateCard: OpenAIRateCard) {
        self.claudeRateCard = claudeRateCard
        self.openAIRateCard = openAIRateCard
        builder = SessionSnapshotBuilder(
            claudeCalculator: ClaudeCostCalculator(rateCard: claudeRateCard),
            openAICalculator: OpenAICostCalculator(rateCard: openAIRateCard),
            timeZone: configuration.timeZone
        )
        publish(force: true)
    }

    /// Writes unsaved fold states to the cache file now.
    /// - Throws: Encoding or file system errors.
    public func saveCache() throws {
        guard let cacheStore, hasUnsavedChanges else { return }
        let cache = SessionIndexCache(
            timeZoneIdentifier: configuration.timeZone.identifier,
            claude: claude,
            codex: codex,
            codexThreadNames: codexThreadNames,
            codexThreadNamesStamp: codexThreadNamesStamp
        )
        try cacheStore.save(cache)
        hasUnsavedChanges = false
        lastSave = .now
    }

    /// Marks the in-memory state as differing from the cache file.
    func noteChanges() {
        hasUnsavedChanges = true
    }

    /// Publishes a new snapshot when forced or when the last one is older than the throttle interval.
    func publish(force: Bool) {
        let now = ContinuousClock.now
        if !force, let lastPublish, now - lastPublish < .milliseconds(300) { return }
        lastPublish = now
        latest = builder.build(
            claude: claude,
            codex: codex,
            codexThreadNames: codexThreadNames,
            isComplete: hasCompletedFullScan,
            now: Date()
        )
        for continuation in observers.values {
            continuation.yield(latest)
        }
    }

    private func saveIfDue() {
        if let lastSave, ContinuousClock.now - lastSave < .seconds(30) { return }
        try? saveCache()
    }

    private func removeObserver(_ id: UUID) {
        observers[id] = nil
    }
}
