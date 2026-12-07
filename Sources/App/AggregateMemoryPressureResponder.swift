import Foundation
import CmuxMemoryPressure

/// Responds to complete aggregate metrics by scheduling only safe idle-agent
/// hibernation while that same aggregate pressure remains observable, and only
/// while the user's agent hibernation setting is on.
@MainActor
final class AggregateMemoryPressureResponder: MemoryPressureResponder {
    let memoryPressureResponderID = "aggregate-idle-agent-hibernation"
    let memoryPressureMinimumSeverity: MemoryPressureSeverity = .warning
    let memoryPressurePriority = 85
    let memoryPressureResponderScope: MemoryPressureResponderScope = .aggregate

    private let controller: AgentHibernationController
    private let isAggregatePressureActive: @MainActor () -> Bool
    private let isHibernationEnabled: @MainActor () -> Bool

    /// `isHibernationEnabled` reads `terminal.agentHibernation.enabled` (default off) on every
    /// sample, so turning the setting off stops pressure hibernation without a restart.
    init(
        controller: AgentHibernationController,
        isAggregatePressureActive: @escaping @MainActor () -> Bool,
        isHibernationEnabled: @escaping @MainActor () -> Bool = { AgentHibernationSettings.isEnabled() }
    ) {
        self.controller = controller
        self.isAggregatePressureActive = isAggregatePressureActive
        self.isHibernationEnabled = isHibernationEnabled
    }

    func shedMemory(for snapshot: MemoryPressureSnapshot) -> MemoryPressureShedResult {
        // Agents must not be interrupted unless the user turned hibernation on: no
        // evaluation is scheduled, and pending aggregate confirmations are dropped.
        guard isHibernationEnabled() else {
            controller.clearAggregateMemoryPressureConfirmations()
            return MemoryPressureShedResult(reclaimedItemCount: 0, detail: "agent-hibernation-off")
        }
        guard let aggregate = snapshot.aggregateMemoryPressure,
              aggregate.isActionable else {
            // A partial process listing must never authorize a teardown.
            return MemoryPressureShedResult(
                reclaimedItemCount: 0,
                detail: "aggregate-metrics-unavailable"
            )
        }

        let responderID = memoryPressureResponderID
        let severity = aggregate.severity
        let isAggregatePressureActive = isAggregatePressureActive
        let isHibernationEnabled = isHibernationEnabled
        // The controller re-checks this before each teardown, so a setting turned off
        // while an evaluation is in flight still stops it.
        let didSchedule = controller.reclaimIdleAgentsForMemoryPressure(
            now: snapshot.sampledAt,
            isPressureStillActive: { isHibernationEnabled() && isAggregatePressureActive() }
        ) { hibernatedCount in
            guard hibernatedCount > 0 else { return }
            MemoryPressureResponderRegistry.logShedAction(
                MemoryPressureShedAction(
                    responderID: responderID,
                    severity: severity,
                    reclaimedItemCount: hibernatedCount,
                    estimatedBytes: nil,
                    detail: "hidden-idle-agents",
                    performedAt: .now
                )
            )
        }
        return MemoryPressureShedResult(
            reclaimedItemCount: 0,
            detail: didSchedule
                ? "aggregate-idle-agent-evaluation"
                : "aggregate-idle-agent-evaluation-in-flight"
        )
    }
}
