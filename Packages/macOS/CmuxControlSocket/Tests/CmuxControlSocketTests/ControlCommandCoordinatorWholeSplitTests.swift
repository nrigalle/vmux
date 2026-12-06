import Foundation
import Testing
@testable import CmuxControlSocket

/// `surface.split` with `whole: true` adds a column or row beside the whole
/// workspace (`cmux new-split --whole right|down|left|up`, item 32).
@MainActor
@Suite("ControlCommandCoordinator whole split")
struct ControlCommandCoordinatorWholeSplitTests {
    private func split(
        _ params: [String: JSONValue],
        resolution: ControlSurfaceSplitResolution = .createFailed
    ) -> (result: ControlCallResult, inputs: ControlSurfaceSplitInputs?) {
        let context = FakeSurfaceControlCommandContext()
        context.splitResolution = resolution
        let coordinator = ControlCommandCoordinator(context: context)
        let result = coordinator.handle(ControlRequest(id: .int(1), method: "surface.split", params: params))
        return (result ?? .err(code: "unhandled", message: "surface.split was not handled", data: nil), context.splitInputs)
    }

    @Test func wholeReachesTheAppAndPlainSplitsStayPerPane() {
        let whole = split(["direction": .string("right"), "whole": .bool(true)])
        #expect(whole.inputs?.wholeWorkspace == true)
        let plain = split(["direction": .string("right")])
        #expect(plain.inputs?.wholeWorkspace == false)
    }

    @Test(arguments: [
        ("right", "Not enough room for a column. Widen the window or close a pane."),
        ("left", "Not enough room for a column. Widen the window or close a pane."),
        ("down", "Not enough room for a row. Make the window taller or close a pane."),
        ("up", "Not enough room for a row. Make the window taller or close a pane."),
    ])
    func aRefusedWholeSplitSaysWhatIsMissing(direction: String, message: String) {
        let refused = split(["direction": .string(direction), "whole": .bool(true)], resolution: .noSpace)
        #expect(refused.result == .err(code: "no_space", message: message, data: nil))
    }

    @Test func wholeTakesOnlyATerminalWithItsOwnSize() {
        let browser = split(["direction": .string("right"), "whole": .bool(true), "type": .string("browser")])
        #expect(browser.inputs == nil)
        guard case .err(let code, _, _) = browser.result else {
            Issue.record("a whole browser split must be refused")
            return
        }
        #expect(code == "invalid_params")

        let sized = split(["direction": .string("right"), "whole": .bool(true), "initial_divider_position": .double(0.3)])
        #expect(sized.inputs == nil)
        guard case .err(let sizedCode, _, _) = sized.result else {
            Issue.record("a whole split with a divider position must be refused")
            return
        }
        #expect(sizedCode == "invalid_params")
    }

    @Test func aWorkspaceWithoutALocalTreeRefusesAWholeSplit() {
        let refused = split(["direction": .string("down"), "whole": .bool(true)], resolution: .wholeSplitUnsupported)
        guard case .err(let code, _, _) = refused.result else {
            Issue.record("expected an error")
            return
        }
        #expect(code == "unsupported")
    }
}
