extension WorkflowRunState {
    /// A step without a session started (script, http, file, condition, wait, reduce, map, pool).
    public mutating func applyStepStarted(blockID: String, at nowMs: Double) {
        updateBlock(blockID) { block in
            block.status = .running
            block.logTail = ""
            block.startedAtMs = block.startedAtMs ?? nowMs
        }
    }

    /// Appends script output to the block's log, keeping the last ``logTailLimit`` UTF-16 units.
    public mutating func applyStepLog(blockID: String, chunk: String) {
        updateBlock(blockID) { block in
            let combined = (block.logTail ?? "") + chunk
            block.logTail = combined.utf16Length > Self.logTailLimit ? combined.utf16Suffix(Self.logTailLimit) : combined
        }
    }

    /// A step finished with `output`; completes the run when nothing is left.
    public mutating func applyStepDone(blockID: String, output: String, at nowMs: Double) {
        updateBlock(blockID) { block in
            block.status = .done
            block.output = output
            block.endedAtMs = nowMs
        }
        finalizeIfComplete(at: nowMs)
    }

    /// A step failed; the run fails with it.
    public mutating func applyStepFailed(blockID: String, reason: String, at nowMs: Double) {
        updateBlock(blockID) { block in
            block.status = .failed
            block.failureReason = reason
            block.endedAtMs = nowMs
        }
        status = .failed
        endedAtMs = nowMs
    }

    /// An approval or input step waits on a person with `message`; the run pauses.
    public mutating func applyPausedForPerson(blockID: String, message: String, at nowMs: Double) {
        updateBlock(blockID) { block in
            block.status = .stuck
            block.stuckReason = message
            block.startedAtMs = block.startedAtMs ?? nowMs
        }
        status = .pausedNeedsInput
    }

    /// An approval was given: the step is done with output `approved` and the run continues.
    public mutating func applyApprovalApproved(blockID: String, at nowMs: Double) {
        updateBlock(blockID) { block in
            block.status = .done
            block.stuckReason = nil
            block.output = "approved"
            block.endedAtMs = nowMs
        }
        status = .running
        finalizeIfComplete(at: nowMs)
    }

    /// A table was submitted: its rows, one compact JSON object per line, become the step's output and
    /// its variable, and the run continues.
    /// - Parameter rows: Normalized rows, see ``InputRowNormalizer``.
    public mutating func applyInputSubmitted(blockID: String, rows: [InputRow], at nowMs: Double) {
        let value = rows.map(\.jsonLine).joined(separator: "\n")
        updateBlock(blockID) { block in
            block.status = .done
            block.stuckReason = nil
            block.output = value
            block.endedAtMs = nowMs
        }
        if case let .input(input)? = workflowSnapshot.block(withID: blockID), let outputVar = input.outputVar {
            variables[outputVar] = value
        }
        status = .running
        finalizeIfComplete(at: nowMs)
    }

    /// Pending blocks among `blockIDs` become skipped; blocks that already ran are left alone.
    public mutating func applyBlocksSkipped(_ blockIDs: [String], at nowMs: Double) {
        let skipped = Set(blockIDs)
        for index in blocks.indices where skipped.contains(blocks[index].blockID) && blocks[index].status == .pending {
            blocks[index].status = .skipped
            blocks[index].startedAtMs = blocks[index].startedAtMs ?? nowMs
            blocks[index].endedAtMs = nowMs
        }
        finalizeIfComplete(at: nowMs)
    }

    /// The first stuck approval step, the one an approval answers.
    public var approvalAwaitingPerson: String? {
        stuckBlock { if case .approval = $0 { return true } else { return false } }
    }

    /// The first stuck input step, the one a table submission answers.
    public var inputAwaitingPerson: String? {
        stuckBlock { if case .input = $0 { return true } else { return false } }
    }

    private func stuckBlock(matching kind: (WorkflowBlock) -> Bool) -> String? {
        blocks.first { block in
            block.status == .stuck && workflowSnapshot.block(withID: block.blockID).map(kind) == true
        }?.blockID
    }
}
