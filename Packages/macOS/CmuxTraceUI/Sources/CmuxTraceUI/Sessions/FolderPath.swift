import Foundation

/// A folder typed or chosen by the person, resolved to an absolute path.
struct FolderPath {
    /// Absolute path with the tilde expanded and surrounding blanks removed; empty when nothing was entered.
    let path: String

    /// Resolves typed or chosen text.
    init(_ text: String) {
        path = (text.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
    }

    /// Whether the path is absolute and names an existing folder.
    var isExistingDirectory: Bool {
        var isDirectory: ObjCBool = false
        return path.hasPrefix("/") && FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// The folder's own name, the default name of its workspace.
    var name: String {
        (path as NSString).lastPathComponent
    }
}
