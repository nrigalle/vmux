import OSLog

/// The hub's signposts, for Instruments on a tagged build: `hub.open`
/// spans a click on a conversation to its thread on screen, and `hub.transcript` the reading of
/// a conversation into rows. Subsystem `com.cmuxterm.app.trace`, category `Hub`; the links
/// model signs `links.chat`, `links.save`, `links.save.background` and `links.history` there too,
/// under `Links`. Nothing is recorded while no instrument listens.
struct HubSignposts {
    private let signposter = OSSignposter(subsystem: "com.cmuxterm.app.trace", category: "Hub")

    /// Starts the interval of a conversation being opened.
    func beginOpen() -> OSSignpostIntervalState {
        signposter.beginInterval("hub.open", id: signposter.makeSignpostID())
    }

    /// Ends it: the thread is on screen.
    func endOpen(_ state: OSSignpostIntervalState) {
        signposter.endInterval("hub.open", state)
    }

    /// Runs `work` inside a `hub.transcript` interval.
    func transcript<T>(_ work: () -> T) -> T {
        let state = signposter.beginInterval("hub.transcript", id: signposter.makeSignpostID())
        defer { signposter.endInterval("hub.transcript", state) }
        return work()
    }
}
