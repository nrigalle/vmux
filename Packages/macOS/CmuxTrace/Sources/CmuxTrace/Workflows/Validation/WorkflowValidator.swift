/// Checks a workflow before it is saved or run, reporting every problem at once in a stable order:
/// the name, then an empty block list (which ends the check), then the agents and the judge agent, then
/// each block in order, then loop, condition and message targets, then triggers.
public struct WorkflowValidator: Sendable {
    private let blockValidator = WorkflowBlockValidator()

    /// Creates a validator.
    public init() {}

    /// Every problem in `workflow`; empty when it can run.
    public func errors(in workflow: Workflow) -> [WorkflowValidationError] {
        var errors: [WorkflowValidationError] = []
        if workflow.name.isJavaScriptBlank {
            errors.append(WorkflowValidationError(code: .emptyName, message: "Pipeline name is required."))
        }
        guard !workflow.blocks.isEmpty else {
            errors.append(WorkflowValidationError(code: .noBlocks, message: "Pipeline must contain at least one block."))
            return errors
        }

        errors += agentErrors(workflow)

        var firstIndex: [String: Int] = [:]
        for (index, block) in workflow.blocks.enumerated() where firstIndex[block.id] == nil {
            firstIndex[block.id] = index
        }
        var seen = Set<String>()
        for block in workflow.blocks {
            if !blockValidator.isValidBlockID(block.id) {
                errors.append(WorkflowValidationError(
                    code: .invalidBlockID,
                    message: "Block id \"\(block.id)\" must use only letters, digits, dots, underscores, or hyphens.",
                    blockID: block.id
                ))
            }
            if seen.contains(block.id) {
                errors.append(WorkflowValidationError(code: .duplicateBlockID, message: "Duplicate block id \(block.id).", blockID: block.id))
            }
            seen.insert(block.id)
            errors += blockValidator.errors(in: block)
            for agentID in Set(block.agentIDs).sorted() where !agentID.isEmpty && workflow.agent(withID: agentID) == nil {
                errors.append(WorkflowValidationError(code: .unknownAgent, message: "Agent \"\(agentID)\" does not exist.", blockID: block.id))
            }
        }

        for (index, block) in workflow.blocks.enumerated() {
            errors += targetErrors(of: block, at: index, firstIndex: firstIndex)
            errors += messageTargetErrors(of: block, in: workflow, at: index)
        }
        errors += triggerErrors(workflow.triggers)
        return errors
    }

    /// Whether `workflow` has no problem.
    public func isValid(_ workflow: Workflow) -> Bool {
        errors(in: workflow).isEmpty
    }

    /// Each agent needs a safe unique id, a name and an effort its provider runs; the judge agent must exist.
    private func agentErrors(_ workflow: Workflow) -> [WorkflowValidationError] {
        var errors: [WorkflowValidationError] = []
        var seen = Set<String>()
        for agent in workflow.agents {
            if !blockValidator.isValidBlockID(agent.id) {
                errors.append(WorkflowValidationError(
                    code: .agentInvalidID,
                    message: "Agent id \"\(agent.id)\" must use only letters, digits, dots, underscores, or hyphens."
                ))
            }
            if seen.contains(agent.id) {
                errors.append(WorkflowValidationError(code: .agentDuplicateID, message: "Duplicate agent id \(agent.id)."))
            }
            seen.insert(agent.id)
            if agent.name.isJavaScriptBlank {
                errors.append(WorkflowValidationError(code: .agentEmptyName, message: "Agent name is required."))
            }
            if !agent.effort.isSupported(by: agent.provider) {
                let provider = agent.provider == .claude ? "Claude" : "Codex"
                errors.append(WorkflowValidationError(
                    code: .agentUnsupportedEffort,
                    message: "Agent \"\(agent.name)\" uses \(agent.effort.rawValue) effort, which \(provider) does not support."
                ))
            }
        }
        if let judge = workflow.judgeAgentID, workflow.agent(withID: judge) == nil {
            errors.append(WorkflowValidationError(code: .unknownAgent, message: "Judge agent \"\(judge)\" does not exist."))
        }
        return errors
    }

    /// A message continues a conversation, so an earlier block must name its target: an agent that
    /// only a message would reach has nothing to continue.
    private func messageTargetErrors(of block: WorkflowBlock, in workflow: Workflow, at index: Int) -> [WorkflowValidationError] {
        guard case let .message(message) = block, !message.targetAgentID.isEmpty,
              workflow.agent(withID: message.targetAgentID) != nil,
              !workflow.blocks[..<index].contains(where: { $0.agentIDs.contains(message.targetAgentID) })
        else { return [] }
        return [WorkflowValidationError(
            code: .messageTargetNotUsed,
            message: "Message \"\(message.name)\" must go to an agent that an earlier step uses.",
            blockID: message.id
        )]
    }

    private func targetErrors(of block: WorkflowBlock, at index: Int, firstIndex: [String: Int]) -> [WorkflowValidationError] {
        switch block {
        case let .loop(loop):
            guard let target = loop.loopBackToBlockID else { return [] }
            guard let targetIndex = firstIndex[target] else {
                return [WorkflowValidationError(code: .loopTargetMissing, message: "Loop \"\(loop.name)\" loops back to a block that does not exist.", blockID: loop.id)]
            }
            guard targetIndex < index else {
                return [WorkflowValidationError(code: .loopTargetNotEarlier, message: "Loop \"\(loop.name)\" must loop back to an earlier block.", blockID: loop.id)]
            }
            return []
        case let .condition(condition):
            guard let target = condition.skipToBlockID else { return [] }
            guard let targetIndex = firstIndex[target] else {
                return [WorkflowValidationError(code: .conditionTargetMissing, message: "Condition \"\(condition.name)\" skips to a block that does not exist.", blockID: condition.id)]
            }
            guard targetIndex > index else {
                return [WorkflowValidationError(code: .conditionTargetNotLater, message: "Condition \"\(condition.name)\" must skip ahead to a later block (or end).", blockID: condition.id)]
            }
            return []
        default:
            return []
        }
    }

    private func triggerErrors(_ triggers: [WorkflowTrigger]) -> [WorkflowValidationError] {
        triggers.compactMap { trigger in
            switch trigger {
            case let .schedule(recurrence, _):
                return recurrence.isValid ? nil : WorkflowValidationError(code: .triggerInvalidSchedule, message: "Schedule trigger needs a valid interval or a day and time.")
            case let .webhook(token, _):
                return token.isJavaScriptBlank ? WorkflowValidationError(code: .triggerEmptyToken, message: "Webhook trigger needs a secret token.") : nil
            }
        }
    }
}
