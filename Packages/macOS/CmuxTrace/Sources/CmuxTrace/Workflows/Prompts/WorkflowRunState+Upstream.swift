extension WorkflowRunState {
    /// `prompt` wrapped with what earlier finished blocks produced, the context a worker, loop evaluator
    /// or parallel worker starts from:
    ///
    /// ```text
    /// <previous_steps>
    /// - Plan: the plan text
    /// </previous_steps>
    ///
    /// <your_task>
    /// the prompt
    /// </your_task>
    /// ```
    ///
    /// Only blocks before `blockID` in workflow order and marked done contribute; the prompt is returned
    /// unchanged when none has anything to say.
    public func promptWithUpstream(for blockID: String, prompt: String) -> String {
        var lines: [String] = []
        for definition in workflowSnapshot.blocks {
            if definition.id == blockID { break }
            guard let run = blockRun(definition.id), let summary = upstreamSummary(of: definition, run: run) else { continue }
            lines.append("- \(definition.name): \(summary)")
        }
        guard !lines.isEmpty else { return prompt }
        return "<previous_steps>\n\(lines.joined(separator: "\n"))\n</previous_steps>\n\n<your_task>\n\(prompt)\n</your_task>"
    }

    private func upstreamSummary(of definition: WorkflowBlock, run: BlockRun) -> String? {
        guard run.status == .done else { return nil }
        if let output = run.output { return output }
        if case .parallel = definition, let parallel = run.parallel {
            if let merger = parallel.mergerSessions.last, let text = merger.outputText { return text }
            let workerTexts = parallel.workerRuns.compactMap { $0.sessions.last?.outputText }
            return workerTexts.isEmpty ? nil : workerTexts.joined(separator: " | ")
        }
        return run.sessions.last?.outputText
    }
}
