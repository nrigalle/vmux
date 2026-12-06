import CmuxControlSocket
import Foundation

/// The `trace.*` socket methods, reached through cmux's command router after its own domains and
/// its remote-relay policy. Team mode is removed: the agents' own hooks still ask two
/// `trace.link.*` questions and get the ordinary empty answer; every other `trace.link.*`
/// method says team mode is gone. The lab's build adds its read-outs and input routes.
extension CmuxTraceRuntime {
    /// Answers a `trace.*` method; nil for a method Trace does not know.
    func controlCommand(method: String, params: [String: Any]) -> ControlCallResult? {
        switch method {
        case "trace.link.session_context":
            return .ok(.object([:]))
        case "trace.link.stop_reminder":
            return .ok(.object(["reminder": .string("")]))
        case _ where method.hasPrefix("trace.link."):
            return .err(code: "team_removed", message: "Team mode is removed from Vmux. Use cmux new-split, send, send-key and read-screen.", data: nil)
#if CMUX_TRACE_LAB
        case "trace.debug.chrome":
            return debugChrome()
        case "trace.debug.snapshot":
            return debugSnapshot(ofTheWindowNamedIn: params)
        case "trace.debug.controls", "trace.debug.elements", "trace.debug.press", "trace.debug.click", "trace.debug.hover",
             "trace.debug.key", "trace.debug.responder", "trace.debug.appearance", "trace.debug.resize", "trace.debug.sheet_snapshot":
            return debugInput(method: method, params: params)
#endif
        default:
            return nil
        }
    }

#if CMUX_TRACE_LAB
    /// The lab's build only: `trace.debug.snapshot` for the window the call is about, by
    /// the rule of every lab method (``debugWindowTarget(_:)``): the picture is never another
    /// window's. The usage card belongs to no window.
    private func debugSnapshot(ofTheWindowNamedIn params: [String: Any]) -> ControlCallResult {
        if params["target"] as? String == "usage_card", params["window_number"] == nil { return debugSnapshot(params) }
        switch debugWindowTarget(params) {
        case let .refused(refusal):
            return refusal
        case let .window(window):
            var named = params
            named["window_number"] = window.windowNumber
            return debugSnapshot(named)
        }
    }
#endif
}
