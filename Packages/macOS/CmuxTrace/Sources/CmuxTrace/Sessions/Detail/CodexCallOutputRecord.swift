import Foundation

/// A Codex `function_call_output` or `custom_tool_call_output` record: the call it answers and whether
/// that call failed.
///
/// An output tells a failure with `success: false`, or with a non-zero exit code in one of the formats
/// Codex tools answer with: the JSON of `shell`, `{"output":"...","metadata":{"exit_code":1}}`, or a
/// header line, `Exit code: 1` for `shell_command` and `apply_patch`, `Process exited with code 1` for
/// `exec_command`. The header ends at `Output:`, so what a command printed never counts.
struct CodexCallOutputRecord: Decodable, Sendable {
    /// The call answered, nil when the record is not an output.
    let callID: String?
    let failed: Bool

    private static let outputTypes: Set<String> = ["function_call_output", "custom_tool_call_output"]
    private static let exitCodePrefixes = ["Exit code: ", "Process exited with code "]
    /// Lines of header searched for an exit code.
    private static let maxHeaderLines = 8

    private enum CodingKeys: String, CodingKey {
        case payload
    }

    private enum PayloadKeys: String, CodingKey {
        case type, output, success
        case callID = "call_id"
    }

    /// One content item of an output given as a list.
    private struct Part: Decodable {
        let text: String?
    }

    init(from decoder: any Decoder) throws {
        let payload = try decoder.container(keyedBy: CodingKeys.self).nestedContainer(keyedBy: PayloadKeys.self, forKey: .payload)
        guard let type = payload.nonEmptyString(forKey: .type), Self.outputTypes.contains(type) else {
            callID = nil
            failed = false
            return
        }
        callID = payload.nonEmptyString(forKey: .callID)
        let output = payload.nonEmptyString(forKey: .output)
            ?? (try? payload.decode([Part].self, forKey: .output))?.first?.text
            ?? ""
        failed = (try? payload.decodeIfPresent(Bool.self, forKey: .success)) == false || Self.reportsFailure(output)
    }

    /// Whether the output carries a non-zero exit code.
    private static func reportsFailure(_ output: String) -> Bool {
        if output.hasPrefix("{"), let metadata = (try? JSONParser().parse(output))?.objectValue?.object("metadata"),
           let exitCode = metadata.number("exit_code") {
            return exitCode != 0
        }
        let header = output.split(maxSplits: maxHeaderLines, omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        for line in header.prefix(maxHeaderLines) {
            if line == "Output:" { break }
            for prefix in exitCodePrefixes where line.hasPrefix(prefix) {
                if let exitCode = Int(line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)) {
                    return exitCode != 0
                }
            }
        }
        return false
    }
}
