/// A script run in the workflow folder, with run variables in its environment; stdout is its output.
public struct ScriptBlock: Sendable, Hashable {
    /// Program that runs the code.
    public enum Interpreter: String, Sendable, Hashable, CaseIterable {
        case bash
        case sh
        case python
        case node
    }

    /// Block id, unique in the workflow.
    public var id: String
    /// Display name.
    public var name: String
    /// Program that runs the code.
    public var interpreter: Interpreter
    /// Source, interpolated strictly (a shell `${HOME}` stays as written).
    public var code: String
    /// Variable receiving the trimmed stdout, or nil.
    public var outputVar: String?

    /// Creates a script block.
    /// - Parameters:
    ///   - id: Block id.
    ///   - name: Display name.
    ///   - interpreter: Interpreter.
    ///   - code: Source.
    ///   - outputVar: Output variable.
    public init(id: String, name: String, interpreter: Interpreter, code: String, outputVar: String?) {
        self.id = id
        self.name = name
        self.interpreter = interpreter
        self.code = code
        self.outputVar = outputVar
    }
}
