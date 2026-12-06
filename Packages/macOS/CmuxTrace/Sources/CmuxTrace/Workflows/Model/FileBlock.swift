/// Reads or writes a file inside the workflow folder.
public struct FileBlock: Sendable, Hashable {
    /// What the block does with the file.
    public enum Operation: String, Sendable, Hashable, CaseIterable {
        /// Writes ``FileBlock/content``; the output is the path.
        case write
        /// Reads the file; the output is its content.
        case read
    }

    /// Block id, unique in the workflow.
    public var id: String
    /// Display name.
    public var name: String
    /// Read or write.
    public var operation: Operation
    /// Path relative to the workflow folder, interpolated strictly.
    public var path: String
    /// Content to write, interpolated strictly; kept (and required on disk) for reads too.
    public var content: String
    /// Variable receiving the output, or nil.
    public var outputVar: String?

    /// Creates a file block.
    /// - Parameters:
    ///   - id: Block id.
    ///   - name: Display name.
    ///   - operation: Read or write.
    ///   - path: Path.
    ///   - content: Content.
    ///   - outputVar: Output variable.
    public init(id: String, name: String, operation: Operation, path: String, content: String, outputVar: String?) {
        self.id = id
        self.name = name
        self.operation = operation
        self.path = path
        self.content = content
        self.outputVar = outputVar
    }
}
