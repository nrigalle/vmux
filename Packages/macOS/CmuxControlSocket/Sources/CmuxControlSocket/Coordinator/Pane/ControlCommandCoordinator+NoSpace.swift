internal import Foundation

/// Shared rendering for a split refused by the minimum pane size (used by
/// `surface.split` and `pane.create`).
extension ControlCommandCoordinator {
    /// `no_space` for a split that would leave a pane below the minimum pane
    /// size even after borrowing room from its row or column. Nothing was
    /// created, so automation can close a pane, enlarge the window, or split
    /// a larger pane and retry.
    var noSpaceForNewPaneResult: ControlCallResult {
        .err(code: "no_space", message: "No space for new pane", data: nil)
    }

    /// `no_space` for a refused whole-workspace column or row, in the words
    /// the app shows: what is missing and how to make room.
    func noRoomForWholeSplitResult(directionRaw: String) -> ControlCallResult {
        let isColumn = ["left", "l", "right", "r"].contains(directionRaw.lowercased())
        let message = isColumn
            ? "Not enough room for a column. Widen the window or close a pane."
            : "Not enough room for a row. Make the window taller or close a pane."
        return .err(code: "no_space", message: message, data: nil)
    }

    /// A whole split creates a terminal and plans its own size, so it refuses
    /// another panel type and an explicit divider position.
    func wholeSplitParamsError(
        _ params: [String: JSONValue],
        dividerPosition: Double?
    ) -> ControlCallResult? {
        if let typeRaw = string(params, "type"), normalizedToken(typeRaw) != "terminal" {
            return .err(
                code: "invalid_params",
                message: "whole only creates a terminal",
                data: .object(["type": .string(typeRaw)])
            )
        }
        if dividerPosition != nil {
            return .err(
                code: "invalid_params",
                message: "whole plans its own size; initial_divider_position is not allowed",
                data: nil
            )
        }
        return nil
    }
}
