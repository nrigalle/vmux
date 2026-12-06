import Foundation

/// Reads and writes the index cache as a binary property list, atomically.
struct SessionIndexCacheStore: Sendable {
    let url: URL

    /// The stored cache, or nil when absent, unreadable, from another version or another time zone.
    func load(timeZone: TimeZone) -> SessionIndexCache? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let cache = try? PropertyListDecoder().decode(SessionIndexCache.self, from: data),
              cache.version == SessionIndexCache.currentVersion,
              cache.timeZoneIdentifier == timeZone.identifier
        else { return nil }
        return cache
    }

    /// Writes `cache`, creating the parent folder when needed.
    /// - Throws: Encoding or file system errors.
    func save(_ cache: SessionIndexCache) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(cache)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
