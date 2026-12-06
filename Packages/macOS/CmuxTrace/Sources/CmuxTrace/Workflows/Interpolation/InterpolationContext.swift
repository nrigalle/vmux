/// Values a `${...}` reference can resolve to while a run executes.
///
/// `${workspace}` is the run folder, `${vars.NAME}` a run variable, `${blocks.ID.output}` the output of a
/// finished (or judging) block. A recognised reference to something missing becomes an empty string so no
/// literal token leaks into a prompt, a URL or code; an unrecognised one, such as a shell `${HOME}`, stays
/// as written. Values are inserted once, never re-interpolated.
public struct InterpolationContext: Sendable, Hashable {
    /// The run's working folder.
    public var workspace: String
    /// Run variables.
    public var variables: [String: String]
    /// Outputs of finished blocks by block id.
    public var blockOutputs: [String: String]

    /// Creates a context.
    /// - Parameters:
    ///   - workspace: Run folder.
    ///   - variables: Run variables.
    ///   - blockOutputs: Block outputs by id.
    public init(workspace: String, variables: [String: String], blockOutputs: [String: String]) {
        self.workspace = workspace
        self.variables = variables
        self.blockOutputs = blockOutputs
    }

    /// `template` with every `${...}` reference resolved.
    /// - Parameters:
    ///   - template: Text containing references.
    ///   - resolvesBareVariables: Also resolve `${NAME}` when `NAME` is a run variable (prompt-like fields);
    ///     strict fields (code, URLs, paths, conditions) leave bare references untouched.
    public func interpolate(_ template: String, resolvesBareVariables: Bool = false) -> String {
        let scalars = Array(template.unicodeScalars)
        var output = String.UnicodeScalarView()
        var index = 0
        while index < scalars.count {
            guard scalars[index] == "$", index + 1 < scalars.count, scalars[index + 1] == "{",
                  let close = scalars[(index + 2)...].firstIndex(of: "}"), close > index + 2
            else {
                output.append(scalars[index])
                index += 1
                continue
            }
            let expression = String(String.UnicodeScalarView(scalars[(index + 2)..<close]))
            if let resolved = resolve(expression.javaScriptTrimmed, resolvesBareVariables: resolvesBareVariables) {
                output.append(contentsOf: resolved.unicodeScalars)
            } else {
                output.append(contentsOf: scalars[index...close])
            }
            index = close + 1
        }
        return String(output)
    }

    private func resolve(_ expression: String, resolvesBareVariables: Bool) -> String? {
        if expression == "workspace" { return workspace }
        if expression.hasPrefix("vars."), case let name = String(expression.dropFirst(5)), name.isIdentifier {
            return variables[name] ?? ""
        }
        if let blockID = blockReference(expression) {
            return blockOutputs[blockID] ?? ""
        }
        if resolvesBareVariables, expression.isIdentifier, let value = variables[expression] {
            return value
        }
        return nil
    }

    /// The id in `blocks.ID.output`; the id may contain dots but no line terminator.
    private func blockReference(_ expression: String) -> String? {
        let prefix = "blocks.", suffix = ".output"
        guard expression.hasPrefix(prefix), expression.hasSuffix(suffix) else { return nil }
        let scalars = Array(expression.unicodeScalars)
        let prefixCount = prefix.unicodeScalars.count, suffixCount = suffix.unicodeScalars.count
        guard scalars.count > prefixCount + suffixCount else { return nil }
        let id = scalars[prefixCount..<(scalars.count - suffixCount)]
        guard !id.contains(where: \.isJavaScriptLineTerminator) else { return nil }
        return String(String.UnicodeScalarView(id))
    }
}
