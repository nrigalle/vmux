import Foundation

/// Turns indexed files into the session list and the daily spend, pricing with the current rate cards.
///
/// Subagent transcripts and child threads bill to the session that spawned them. Usage the list cannot
/// show (orphaned subagents, non-interactive Codex runs) still counts in the daily totals.
struct SessionSnapshotBuilder: Sendable {
    let claudeCalculator: ClaudeCostCalculator
    let openAICalculator: OpenAICostCalculator
    let timeZone: TimeZone

    /// Builds a snapshot from the index state.
    func build(
        claude: [String: ClaudeIndexEntry],
        codex: [String: IndexedFile<CodexRolloutState>],
        codexThreadNames: [String: String],
        isComplete: Bool,
        now: Date
    ) -> SessionIndexSnapshot {
        // Each agent's spend is kept apart, then added up for the totals.
        var claudeDaily = PricedUsage()
        var codexDaily = PricedUsage()
        var sessions = claudeSessions(claude, daily: &claudeDaily)
        sessions += codexSessions(codex, names: codexThreadNames, daily: &codexDaily)
        sessions.sort { $0.lastActivityAt > $1.lastActivityAt }
        var daily = claudeDaily
        daily.merge(codexDaily)
        return SessionIndexSnapshot(
            sessions: sessions,
            costByDay: daily.costByDay,
            costByDayByProvider: [.claude: claudeDaily.costByDay, .codex: codexDaily.costByDay],
            isComplete: isComplete,
            builtAt: now
        )
    }

    private func claudeSessions(_ entries: [String: ClaudeIndexEntry], daily: inout PricedUsage) -> [SessionSummary] {
        var mains: [String: (path: String, entry: ClaudeIndexEntry)] = [:]
        var subagentUsage: [String: ClaudeUsageBuckets] = [:]
        var subagentActivity: [String: Date] = [:]
        var subagentSkipped = Set<String>()
        var subagentTools: [String: Int] = [:]

        for (path, entry) in entries {
            if entry.isSubagent {
                subagentUsage[entry.sessionID, default: ClaudeUsageBuckets()].merge(usage(of: entry))
                let activity = entry.file.state.lastActivityAt ?? entry.file.stamp.modified
                if activity > (subagentActivity[entry.sessionID] ?? .distantPast) {
                    subagentActivity[entry.sessionID] = activity
                }
                if entry.file.state.oversizedLines > 0 { subagentSkipped.insert(entry.sessionID) }
                subagentTools[entry.sessionID, default: 0] += entry.file.state.toolCalls
            } else if let existing = mains[entry.sessionID], existing.entry.file.stamp.modified >= entry.file.stamp.modified {
                continue
            } else {
                mains[entry.sessionID] = (path, entry)
            }
        }

        var sessions: [SessionSummary] = []
        for (sessionID, main) in mains {
            var buckets = usage(of: main.entry)
            if let subagents = subagentUsage.removeValue(forKey: sessionID) { buckets.merge(subagents) }
            let priced = claudeCalculator.price(buckets)
            daily.merge(priced)
            let state = main.entry.file.state
            let ownActivity = state.lastActivityAt ?? main.entry.file.stamp.modified
            sessions.append(SessionSummary(
                id: SessionID(provider: .claude, nativeID: sessionID),
                automaticTitle: state.customTitle ?? state.aiTitle,
                firstPrompt: state.firstPrompt,
                cwd: state.cwd,
                gitBranch: state.gitBranch,
                model: state.model,
                startedAt: state.startedAt,
                lastActivityAt: max(ownActivity, subagentActivity[sessionID] ?? .distantPast),
                usage: priced,
                contextTokens: state.contextTokens,
                toolCalls: state.toolCalls + (subagentTools[sessionID] ?? 0),
                transcriptPath: main.path,
                hasSkippedLines: state.oversizedLines > 0 || subagentSkipped.contains(sessionID)
            ))
        }
        for orphan in subagentUsage.values {
            daily.merge(claudeCalculator.price(orphan))
        }
        return sessions
    }

    private func usage(of entry: ClaudeIndexEntry) -> ClaudeUsageBuckets {
        entry.file.state.usage(using: ClaudeTranscriptContext(timeZone: timeZone, fileCreated: entry.file.stamp.created))
    }
}
