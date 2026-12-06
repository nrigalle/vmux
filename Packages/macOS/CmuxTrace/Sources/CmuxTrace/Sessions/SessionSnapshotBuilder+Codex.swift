import Foundation

extension SessionSnapshotBuilder {
    /// Codex threads a person can resume, each billed with its continuation files and descendants.
    func codexSessions(
        _ files: [String: IndexedFile<CodexRolloutState>],
        names: [String: String],
        daily: inout PricedUsage
    ) -> [SessionSummary] {
        let graph = CodexThreadGraph(files: files)
        for segment in graph.unplaced {
            daily.merge(openAICalculator.price(segment.file.state.usage))
        }

        var usageByRoot: [String: OpenAIUsageBuckets] = [:]
        var activityByRoot: [String: Date] = [:]
        for (threadID, parts) in graph.segments {
            let root = graph.root(of: threadID)
            for part in parts {
                usageByRoot[root, default: OpenAIUsageBuckets()].merge(part.file.state.usage)
                let activity = part.file.state.lastActivityAt ?? part.file.stamp.modified
                if activity > (activityByRoot[root] ?? .distantPast) { activityByRoot[root] = activity }
            }
        }

        var sessions: [SessionSummary] = []
        for (root, buckets) in usageByRoot {
            let priced = openAICalculator.price(buckets)
            daily.merge(priced)
            guard graph.isInteractiveRoot(root), let parts = graph.segments[root] else { continue }
            let ordered = parts.sorted { ($0.file.state.createdAt ?? $0.file.stamp.created) < ($1.file.state.createdAt ?? $1.file.stamp.created) }
            guard let first = ordered.first, let latest = ordered.last else { continue }
            sessions.append(SessionSummary(
                id: SessionID(provider: .codex, nativeID: root),
                automaticTitle: names[root],
                firstPrompt: ordered.lazy.compactMap(\.file.state.firstPrompt).first,
                cwd: latest.file.state.cwd ?? first.file.state.cwd,
                gitBranch: nil,
                model: latest.file.state.model,
                startedAt: first.file.state.createdAt,
                lastActivityAt: activityByRoot[root] ?? latest.file.stamp.modified,
                usage: priced,
                contextTokens: nil,
                toolCalls: nil,
                transcriptPath: latest.path,
                hasSkippedLines: parts.contains { $0.file.state.oversizedLines > 0 }
            ))
        }
        return sessions
    }
}
