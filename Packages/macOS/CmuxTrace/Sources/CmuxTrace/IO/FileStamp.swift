internal import Darwin
public import Foundation

/// Identity and size of a file at one instant, used to decide between an append read and a full rescan.
public struct FileStamp: Sendable, Hashable, Codable {
    /// Inode number; a different inode at the same path means the file was replaced.
    public let inode: UInt64
    /// Size in bytes.
    public let size: UInt64
    /// Last content modification.
    public let modified: Date
    /// Creation time, used to order files that replay each other's records.
    public let created: Date

    /// Creates a stamp from explicit values.
    /// - Parameters:
    ///   - inode: Inode number.
    ///   - size: Size in bytes.
    ///   - modified: Last modification time.
    ///   - created: Creation time.
    public init(inode: UInt64, size: UInt64, modified: Date, created: Date) {
        self.inode = inode
        self.size = size
        self.modified = modified
        self.created = created
    }

    /// Reads the stamp of a regular file, or nil when the path is missing or not a regular file.
    public init?(path: String) {
        var info = stat()
        guard stat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        inode = UInt64(info.st_ino)
        size = UInt64(info.st_size)
        modified = Date(timespec: info.st_mtimespec)
        created = Date(timespec: info.st_birthtimespec)
    }

    /// Whether `newer` can only be this file with bytes appended: same inode, not smaller,
    /// and a size increase whenever the modification time moved.
    func admitsAppend(_ newer: FileStamp) -> Bool {
        guard newer.inode == inode, newer.size >= size else { return false }
        return newer.size > size || newer.modified == modified
    }
}

private extension Date {
    init(timespec value: timespec) {
        self.init(timeIntervalSince1970: TimeInterval(value.tv_sec) + TimeInterval(value.tv_nsec) / 1_000_000_000)
    }
}
