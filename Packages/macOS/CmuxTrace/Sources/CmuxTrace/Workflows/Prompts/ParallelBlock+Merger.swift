extension ParallelBlock {
    /// The merger's task: every worker's result, then the merger goal.
    ///
    /// Workers pass their answer (their judged summary when they produced no text), so the merger
    /// combines actual results rather than one-sentence verdicts.
    /// - Parameters:
    ///   - workerResults: Result text by worker id.
    ///   - interpolatedGoal: ``mergerGoal`` after interpolation with bare variables.
    public func mergerPrompt(workerResults: [String: String], interpolatedGoal: String) -> String {
        var lines = ["Merge the results of \(workers.count) parallel worker(s).", "", "Worker outputs:"]
        lines += workers.map { "- \($0.name): \(workerResults[$0.id] ?? "(no summary)")" }
        lines += ["", "Merger goal: \(interpolatedGoal)"]
        return lines.joined(separator: "\n")
    }

    /// Result text of each worker from its latest session: its answer, else its summary.
    public func workerResults(in run: BlockRun) -> [String: String] {
        var results: [String: String] = [:]
        for worker in run.parallel?.workerRuns ?? [] {
            if let text = worker.sessions.last?.outputText { results[worker.workerBlockID] = text }
        }
        return results
    }
}
