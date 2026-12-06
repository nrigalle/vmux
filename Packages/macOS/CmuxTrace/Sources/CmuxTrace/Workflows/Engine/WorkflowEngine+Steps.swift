import Foundation

extension WorkflowEngine {
    /// Marks a step as started and saves it: steps without a session, and the map, pool and reduce blocks.
    func startStep(_ blockID: String) async {
        update { $0.applyStepStarted(blockID: blockID, at: nowMs) }
        await commit()
    }

    /// Records a step's output and its output variable; the caller commits.
    func finishStep(_ blockID: String, output: String, outputVar: String?) {
        update { state in
            state.applyStepDone(blockID: blockID, output: output, at: nowMs)
            if let outputVar { state.setVariable(outputVar, to: output) }
        }
    }

    /// A script, HTTP or file step, as `runDeterministicBlock` does: `produce` computes the output; its
    /// error fails the step with the error's reason, unless Stop cut it short.
    func runStep(_ blockID: String, outputVar: String?, produce: () async throws -> String) async throws -> BlockCompletion {
        await startStep(blockID)
        let output: String
        do {
            output = try await produce()
        } catch {
            try ensureNotStopped()
            if error is CancellationError { throw WorkflowEngineStop.interrupted }
            let reason = failureReason(error)
            update { $0.applyStepFailed(blockID: blockID, reason: reason, at: nowMs) }
            await commit()
            throw WorkflowEngineStop.failed(reason)
        }
        try ensureNotStopped()
        finishStep(blockID, output: output, outputVar: outputVar)
        await commit()
        return .success
    }

    /// Runs a script in the run folder with the run variables in its environment; its trimmed standard
    /// output is the step's output, a non-zero exit fails it with the most telling stream.
    func scriptOutput(_ script: ScriptBlock) async throws -> String {
        let current = try activeRun()
        let code = try interpolation().interpolate(script.code)
        let log = StepLogBuffer()
        // Output that arrived before the script ended (or failed) stays in the block's log.
        defer { closeLog(log, blockID: script.id) }
        let result = try await stepRunner.runScript(
            script.interpreter,
            code: code,
            workingDirectory: current.workingDirectory,
            variables: current.state.variables,
            log: logSink(into: log, blockID: script.id, drive: current.drive)
        )
        guard result.exitCode == 0 else {
            let standardError = result.standardError.javaScriptTrimmed
            let detail = standardError.isEmpty ? result.standardOutput.javaScriptTrimmed : standardError
            throw WorkflowStepError(reason: "Script exited with code \(result.exitCode)" + (detail.isEmpty ? "" : ": \(detail)"))
        }
        return result.standardOutput.javaScriptTrimmed
    }

    /// Sends an HTTP request whose URL, headers and body are interpolated strictly; the response body is
    /// the output, a status of 400 or more fails the step.
    func httpOutput(_ http: HTTPBlock) async throws -> String {
        let context = try interpolation()
        let url = context.interpolate(http.url)
        let headers = http.headers.map { HTTPBlock.Header(name: context.interpolate($0.name), value: context.interpolate($0.value)) }
        let result = try await stepRunner.send(method: http.method, url: url, headers: headers, body: http.body.map { context.interpolate($0) })
        guard result.status < 400 else {
            throw WorkflowStepError(reason: "HTTP \(http.method.rawValue) \(url) returned \(result.status)")
        }
        return result.body
    }

    /// Reads a file of the run folder (its content is the output) or writes one (its path is the output).
    func fileOutput(_ file: FileBlock) async throws -> String {
        let current = try activeRun()
        let context = try interpolation()
        let path = context.interpolate(file.path)
        switch file.operation {
        case .write:
            try await stepRunner.writeFile(path, content: context.interpolate(file.content), root: current.workingDirectory)
            return path
        case .read:
            return try await stepRunner.readFile(path, root: current.workingDirectory)
        }
    }

    /// Evaluates a condition; its output is `true` or `false`, and false skips the blocks up to its rejoin
    /// block (the rest of the run when it has none).
    func runCondition(_ condition: ConditionBlock) async throws -> BlockCompletion {
        await startStep(condition.id)
        let holds = try interpolation().evaluateCondition(condition.expression)
        update { state in
            state.applyStepDone(blockID: condition.id, output: holds ? "true" : "false", at: nowMs)
            if !holds {
                state.applyBlocksSkipped(state.workflowSnapshot.blocksSkipped(byCondition: condition.id, skipTo: condition.skipToBlockID), at: nowMs)
            }
        }
        await commit()
        return .success
    }

    /// Sleeps the block's duration; Stop cuts the sleep short and interrupts the run.
    func runWait(_ wait: WaitBlock) async throws -> BlockCompletion {
        await startStep(wait.id)
        do {
            try await sleep(.milliseconds(min(wait.durationMs, Self.longestWaitMs)))
        } catch {
            throw WorkflowEngineStop.interrupted
        }
        try ensureNotStopped()
        let waited = JavaScriptNumberFormatter().string(from: wait.durationMs)
        update { $0.applyStepDone(blockID: wait.id, output: "Waited \(waited)ms", at: nowMs) }
        await commit()
        return .success
    }

    /// Stops the run at an approval or input step with its interpolated message (the block's default
    /// when it interpolates to nothing); the dispatch saves the paused run and returns.
    func pauseForPerson(_ blockID: String, message: String, fallback: String) async throws -> Never {
        let text = try interpolation().interpolate(message, resolvesBareVariables: true)
        update { $0.applyPausedForPerson(blockID: blockID, message: text.isEmpty ? fallback : text, at: nowMs) }
        throw WorkflowEngineStop.paused
    }

    /// The log callback of a script step. Output goes to `buffer`; the first chunk after each flush
    /// schedules the next flush one interval later, on this drive only.
    private func logSink(into buffer: StepLogBuffer, blockID: String, drive: Int) -> @Sendable (String) -> Void {
        let sleep = sleep
        return { chunk in
            buffer.append(chunk) {
                Task {
                    do {
                        try await sleep(Self.logFlushInterval)
                    } catch {
                        return
                    }
                    await self.flushLog(buffer, blockID: blockID, drive: drive)
                }
            }
        }
    }

    /// Moves the output gathered since the last flush into the block's log, then saves and publishes it.
    private func flushLog(_ buffer: StepLogBuffer, blockID: String, drive: Int) async {
        let chunk = buffer.take()
        guard !chunk.isEmpty, run?.drive == drive else { return }
        update { $0.applyStepLog(blockID: blockID, chunk: chunk) }
        await commit()
    }

    /// Closes a step's log and moves what is left into the state; the step's next commit saves it.
    private func closeLog(_ buffer: StepLogBuffer, blockID: String) {
        let rest = buffer.close()
        guard !rest.isEmpty else { return }
        update { $0.applyStepLog(blockID: blockID, chunk: rest) }
    }
}
