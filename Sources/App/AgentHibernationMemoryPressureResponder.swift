import Foundation
import CmuxMemoryPressure

/// Responds to critical system memory pressure by scheduling safe idle-agent
/// hibernation, only while the user's agent hibernation setting is on.
@MainActor
final class AgentHibernationMemoryPressureResponder: MemoryPressureResponder {
    let memoryPressureResponderID = "idle-agent-hibernation"
    let memoryPressureMinimumSeverity: MemoryPressureSeverity = .critical
    let memoryPressurePriority = 80

    private let controller: AgentHibernationController
    private let isPressureCritical: @MainActor () -> Bool
    private let isHibernationEnabled: @MainActor () -> Bool

    /// `isHibernationEnabled` reads `terminal.agentHibernation.enabled` (default off) on every
    /// sample, so turning the setting off stops pressure hibernation without a restart.
    init(
        controller: AgentHibernationController,
        isPressureCritical: @escaping @MainActor () -> Bool,
        isHibernationEnabled: @escaping @MainActor () -> Bool = { AgentHibernationSettings.isEnabled() }
    ) {
        self.controller = controller
        self.isPressureCritical = isPressureCritical
        self.isHibernationEnabled = isHibernationEnabled
    }

    func shedMemory(for snapshot: MemoryPressureSnapshot) -> MemoryPressureShedResult {
        // Agents must not be interrupted unless the user turned hibernation on: no
        // evaluation is scheduled, and pending pressure confirmations are dropped.
        guard isHibernationEnabled() else {
            controller.clearMemoryPressureConfirmations()
            return MemoryPressureShedResult(reclaimedItemCount: 0, detail: "agent-hibernation-off")
        }
        let responderID = memoryPressureResponderID
        let severity = snapshot.severity
        let isPressureCritical = isPressureCritical
        let isHibernationEnabled = isHibernationEnabled
        // The controller re-checks this before each teardown, so a setting turned off
        // while an evaluation is in flight still stops it.
        let didSchedule = controller.reclaimIdleAgentsForSystemMemoryPressure(
            now: snapshot.sampledAt,
            isPressureStillCritical: { isHibernationEnabled() && isPressureCritical() }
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
                ? "hidden-idle-agent-evaluation"
                : "hidden-idle-agent-evaluation-in-flight"
        )
    }
}
