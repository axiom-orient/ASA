import Foundation

public enum TaskReducer {
    public static let humanResponseSignal = "human_response"
    public static let backgroundResultSignal = "background_result"

    public static func reduce(_ state: TaskState, _ event: TaskEvent) throws -> TaskReduction {
        var next = state
        next.version += 1
        next.pending = nil

        switch event {
        case .start(let input):
            let start = normalizeStartInput(input)
            next.runID = start.runID
            next.goal = Goal(text: start.text)
            next.start = start
            next.context.taskRoot = start.taskRoot
            next.context.bindings = start.bindings
            next.context.userEvidence = start.userEvidence
            next.context.collectedEvidence = []
            next.context.skillBlocks = start.skillBlocks
            next.phase = .plan
            let command = TaskCommand.callModel(ModelCommand(
                purpose: "plan",
                input: PromptInput(goal: next.goal.text, taskRoot: next.context.taskRoot, bindings: next.context.bindings, userEvidence: next.context.userEvidence),
                key: dedupeKey(runID: next.runID, purpose: "plan", version: next.version)
            ))
            next.pending = pending(command)
            return TaskReduction(state: next, commands: [command])

        case .planProposed(let plan):
            let plan = normalizePlan(plan)
            next.plan = plan
            if let question = plan.questions.first {
                next.phase = .wait
                let signal = plan.waitSignal.isEmpty ? humanResponseSignal : plan.waitSignal
                let ask = TaskCommand.askHuman(AskHumanCommand(
                    question: question,
                    binding: plan.waitBinding,
                    key: dedupeKey(runID: next.runID, purpose: "ask", version: next.version)
                ))
                let wait = TaskCommand.waitForSignal(WaitForSignalCommand(
                    signal: signal,
                    binding: plan.waitBinding,
                    key: dedupeKey(runID: next.runID, purpose: "wait", version: next.version)
                ))
                next.pending = waitPending(wait: wait, ask: ask)
                return TaskReduction(state: next, commands: [ask, wait])
            }
            return continueActing(from: next)

        case .actionProposed(let proposal):
            let proposal = try normalizeAction(proposal)
            let command = try commandFromAction(state: next, action: proposal)
            next.phase = .act
            next.pending = pending(command)
            return TaskReduction(state: next, commands: [command])

        case .fileRead(let snapshot):
            next.context.files = mergeFileSnapshot(next.context.files, snapshot)
            return continueActing(from: next)

        case .fileWritten(let snapshot):
            let normalizedSnapshot = normalizedFileSnapshot(snapshot)
            next.context.files = mergeFileSnapshot(next.context.files, normalizedSnapshot)
            next.context.lastOutput = "wrote \(normalizedSnapshot.path)".trimmed
            return continueActing(from: next)

        case .fileEdited(_, let after):
            let normalizedSnapshot = normalizedFileSnapshot(after)
            next.context.files = mergeFileSnapshot(next.context.files, normalizedSnapshot)
            next.context.lastOutput = "edited \(normalizedSnapshot.path)".trimmed
            return continueActing(from: next)

        case .fileMultiEdited(_, let after, let applied):
            let normalizedSnapshot = normalizedFileSnapshot(after)
            next.context.files = mergeFileSnapshot(next.context.files, normalizedSnapshot)
            next.context.lastOutput = "applied \(applied) edits to \(normalizedSnapshot.path)".trimmed
            return continueActing(from: next)

        case .evidenceCollected(let source, let items):
            let compactedItems = compactStrings(items)
            next.context.collectedEvidence = mergeEvidence(next.context.collectedEvidence, compactedItems)
            let normalizedSource = source.trimmed.isEmpty ? "evidence" : source.trimmed
            next.context.lastOutput = "collected \(compactedItems.count) evidence item(s) via \(normalizedSource)"
            return continueActing(from: next)

        case .humanResponded(let response):
            return try resumeFromSignal(previous: state, next: next, signal: humanResponseSignal, payload: response)

        case .signalReceived(let signal, let payload):
            return try resumeFromSignal(previous: state, next: next, signal: signal, payload: payload)

        case .timeoutFired(let key):
            return try failFromTimeout(previous: state, next: next, key: key)

        case .executionCompleted(let output):
            next.context.lastOutput = output.trimmed
            next.result = TaskResult(output: next.context.lastOutput)
            next.phase = .verify
            let command = TaskCommand.runChecks(RunChecksCommand(
                suite: defaultChecks(for: next),
                key: dedupeKey(runID: next.runID, purpose: "verify", version: next.version)
            ))
            next.pending = pending(command)
            return TaskReduction(state: next, commands: [command])

        case .verificationReported(let report):
            next.verification = report
            if report.passed {
                next.phase = .done
                return TaskReduction(state: next)
            }
            next.phase = .failed
            next.failure = Failure(code: "verification_failed", message: failureMessage(report))
            return TaskReduction(state: next)

        case .failed(let failure):
            next.phase = .failed
            next.failure = failure
            return TaskReduction(state: next)
        }
    }

    private static func continueActing(from state: TaskState) -> TaskReduction {
        var next = state
        next.phase = .act
        let command = TaskCommand.callModel(ModelCommand(
            purpose: "act",
            input: promptInput(next),
            key: dedupeKey(runID: next.runID, purpose: "act", version: next.version)
        ))
        next.pending = pending(command)
        return TaskReduction(state: next, commands: [command])
    }

    public static func replay(_ events: [TaskEvent]) throws -> TaskState {
        try replay(from: TaskState(), events)
    }

    public static func replay(from state: TaskState, _ events: [TaskEvent]) throws -> TaskState {
        var current = state
        for event in events {
            current = try reduce(current, event).state
        }
        return current
    }

    public static func defaultChecks(for state: TaskState) -> [Check] {
        var suite = [
            Check(name: "plan_present"),
            Check(name: "plan_steps_present"),
            Check(name: "result_non_empty"),
            Check(name: "result_no_placeholders")
        ]
        if !state.context.userEvidence.isEmpty || !state.context.collectedEvidence.isEmpty {
            suite.append(Check(name: "evidence_citations_valid"))
            suite.append(Check(name: "result_claim_coverage"))
            suite.append(Check(name: "relevant_evidence_conflicts_resolved"))
        }
        if !state.context.userEvidence.isEmpty {
            suite.append(Check(name: "user_evidence_present"))
            suite.append(Check(name: "user_evidence_cited"))
        }
        return suite
    }

    public static func normalizeStartInput(_ input: StartInput) -> StartInput {
        StartInput(
            runID: input.runID.trimmed,
            text: input.text.trimmed,
            taskRoot: input.taskRoot.trimmed,
            bindings: cloneBindings(input.bindings),
            userEvidence: compactStrings(input.userEvidence),
            skillBlocks: compactStrings(input.skillBlocks)
        )
    }

    public static func stateStartInput(_ state: TaskState) -> StartInput {
        if let start = state.start {
            return normalizeStartInput(start)
        }
        return normalizeStartInput(StartInput(
            runID: state.runID,
            text: state.goal.text,
            taskRoot: state.context.taskRoot,
            bindings: state.context.bindings,
            userEvidence: state.context.userEvidence,
            skillBlocks: state.context.skillBlocks
        ))
    }

    public static func startInputsEqual(_ left: StartInput, _ right: StartInput) -> Bool {
        normalizeStartInput(left) == normalizeStartInput(right)
    }

    public static func ensureStateStartInput(_ state: TaskState) -> TaskState {
        if state.start != nil || state.version == 0 {
            return state
        }
        let start = stateStartInput(state)
        if start.runID.isEmpty && start.text.isEmpty && start.taskRoot.isEmpty && start.bindings.isEmpty && start.userEvidence.isEmpty && start.skillBlocks.isEmpty {
            return state
        }
        var next = state
        next.start = start
        return next
    }

    package static func normalizePlan(_ plan: Plan) -> Plan {
        var output = Plan(
            summary: plan.summary.trimmed,
            steps: compactStrings(plan.steps),
            questions: compactStrings(plan.questions),
            waitSignal: plan.waitSignal.trimmed,
            waitBinding: plan.waitBinding.trimmed,
            waitTimeout: plan.waitTimeout.trimmed
        )
        if output.summary.isEmpty {
            output.summary = "execute the requested task"
        }
        return output
    }

    package static func normalizeAction(_ action: ActionProposal) throws -> ActionProposal {
        let output = ActionProposal(
            type: action.type,
            path: action.path.trimmed,
            url: action.url.trimmed,
            prompt: action.prompt.trimmed,
            content: action.content,
            oldString: action.oldString,
            newString: action.newString,
            edits: action.edits,
            pattern: action.pattern.trimmed,
            query: action.query.trimmed,
            glob: action.glob.trimmed,
            offset: action.offset,
            limit: action.limit
        )
        try validateAction(output)
        return output
    }

    package static func validateAction(_ action: ActionProposal) throws {
        switch action.type {
        case .read, .write:
            if action.path.isEmpty { throw Failure(message: "action path is required") }
        case .edit:
            if action.path.isEmpty { throw Failure(message: "action path is required") }
            if action.oldString.isEmpty { throw Failure(message: "edit old_string is required") }
        case .multiedit:
            if action.path.isEmpty { throw Failure(message: "action path is required") }
            if action.edits.isEmpty { throw Failure(message: "multiedit requires at least one edit") }
            for (index, edit) in action.edits.enumerated() where edit.oldString.isEmpty {
                throw Failure(message: "multiedit edit \(index) old_string is required")
            }
        case .evidenceRead:
            if action.path.isEmpty { throw Failure(message: "evidence_read path is required") }
        case .grep:
            if action.pattern.isEmpty { throw Failure(message: "grep pattern is required") }
        case .glob:
            if action.pattern.isEmpty { throw Failure(message: "glob pattern is required") }
        case .semanticSearch:
            if action.query.isEmpty { throw Failure(message: "semantic_search query is required") }
        case .webFetch:
            if action.url.isEmpty { throw Failure(message: "web_fetch url is required") }
        case .webSearch:
            if action.query.isEmpty { throw Failure(message: "web_search query is required") }
        }
    }

    package static func commandFromAction(state: TaskState, action: ActionProposal) throws -> TaskCommand {
        switch action.type {
        case .read:
            return .readFile(ReadFileCommand(path: action.path, key: dedupeKey(runID: state.runID, purpose: "read", version: state.version)))
        case .write:
            return .writeFile(WriteFileCommand(path: action.path, content: action.content, key: dedupeKey(runID: state.runID, purpose: "write", version: state.version)))
        case .edit:
            return .editFile(EditFileCommand(path: action.path, oldString: action.oldString, newString: action.newString, key: dedupeKey(runID: state.runID, purpose: "edit", version: state.version)))
        case .multiedit:
            return .multiEditFile(MultiEditFileCommand(path: action.path, edits: action.edits, key: dedupeKey(runID: state.runID, purpose: "multiedit", version: state.version)))
        case .evidenceRead:
            return .readEvidence(ReadEvidenceCommand(path: action.path, offset: action.offset, limit: action.limit, key: dedupeKey(runID: state.runID, purpose: "evidence_read", version: state.version)))
        case .grep:
            return .grepEvidence(GrepEvidenceCommand(pattern: action.pattern, glob: action.glob, key: dedupeKey(runID: state.runID, purpose: "grep", version: state.version)))
        case .glob:
            return .globEvidence(GlobEvidenceCommand(pattern: action.pattern, key: dedupeKey(runID: state.runID, purpose: "glob", version: state.version)))
        case .semanticSearch:
            return .semanticSearch(SemanticSearchCommand(query: action.query, glob: action.glob, limit: action.limit, key: dedupeKey(runID: state.runID, purpose: "semantic_search", version: state.version)))
        case .webFetch:
            return .webFetch(WebFetchCommand(url: action.url, prompt: action.prompt, key: dedupeKey(runID: state.runID, purpose: "web_fetch", version: state.version)))
        case .webSearch:
            return .webSearch(WebSearchCommand(query: action.query, limit: action.limit, key: dedupeKey(runID: state.runID, purpose: "web_search", version: state.version)))
        }
    }

    package static func promptInput(_ state: TaskState) -> PromptInput {
        PromptInput(
            goal: state.goal.text,
            taskRoot: state.context.taskRoot,
            planSummary: state.plan?.summary ?? "",
            planSteps: state.plan?.steps ?? [],
            bindings: state.context.bindings,
            clarifications: state.context.clarifications,
            userEvidence: state.context.userEvidence,
            collectedEvidence: state.context.collectedEvidence,
            skillBlocks: state.context.skillBlocks,
            signals: state.context.signals,
            files: state.context.files,
            lastOutput: state.context.lastOutput
        )
    }

    package static func pending(_ command: TaskCommand) -> PendingCommand {
        switch command {
        case .askHuman(let command):
            return PendingCommand(kind: "task.ask_human", key: command.key, question: command.question.trimmed, binding: command.binding.trimmed)
        case .waitForSignal(let command):
            return PendingCommand(kind: "task.wait_for_signal", key: command.key, signal: command.signal.trimmed, binding: command.binding.trimmed)
        default:
            return PendingCommand(kind: command.kind, key: command.key)
        }
    }

    package static func waitPending(wait: TaskCommand, ask: TaskCommand) -> PendingCommand {
        var output = pending(wait)
        if case .askHuman(let askCommand) = ask {
            output.question = askCommand.question.trimmed
            output.binding = askCommand.binding.trimmed
        }
        return output
    }

    package static func dedupeKey(runID: String, purpose: String, version: UInt64) -> String {
        "\(runID.trimmed):\(purpose):\(version)"
    }

    package static func mergeFileSnapshot(_ values: [FileSnapshot], _ next: FileSnapshot) -> [FileSnapshot] {
        let next = normalizedFileSnapshot(next)
        if next.path.isEmpty {
            return values
        }
        var output: [FileSnapshot] = []
        var replaced = false
        for item in values {
            if item.path.trimmed == next.path {
                output.append(next)
                replaced = true
            } else {
                output.append(item)
            }
        }
        if !replaced {
            output.append(next)
        }
        return output
    }

    package static func normalizedFileSnapshot(_ snapshot: FileSnapshot) -> FileSnapshot {
        var output = snapshot
        output.path = output.path.trimmed
        return output
    }

    package static func compactStrings(_ values: [String]) -> [String] {
        values.compacted()
    }

    package static func cloneBindings(_ values: [String: String]) -> [String: String] {
        var output: [String: String] = [:]
        for (key, value) in values {
            let key = key.trimmed
            let value = value.trimmed
            if !key.isEmpty && !value.isEmpty {
                output[key] = value
            }
        }
        return output
    }

    package static func mergeBinding(_ values: [String: String], key: String, value: String) -> [String: String] {
        let key = key.trimmed
        let value = value.trimmed
        var output = cloneBindings(values)
        if !key.isEmpty && !value.isEmpty {
            output[key] = value
        }
        return output
    }

    package static func mergeEvidence(_ current: [String], _ incoming: [String]) -> [String] {
        (compactStrings(current) + compactStrings(incoming)).uniquedPreservingOrder()
    }

    package static func appendSignalFact(_ current: [SignalFact], _ fact: SignalFact) -> [SignalFact] {
        let signal = fact.signal.trimmed
        if signal.isEmpty { return current }
        return current + [SignalFact(signal: signal, question: fact.question.trimmed, binding: fact.binding.trimmed, payload: fact.payload.trimmed)]
    }

    package static func failureMessage(_ report: VerificationReport) -> String {
        if !report.summary.trimmed.isEmpty {
            return report.summary.trimmed
        }
        for check in report.checks where !check.passed {
            if !check.output.trimmed.isEmpty { return check.output.trimmed }
            if !check.name.trimmed.isEmpty { return check.name.trimmed }
        }
        return "verification failed"
    }

    package static func resumeFromSignal(previous state: TaskState, next: TaskState, signal rawSignal: String, payload rawPayload: String) throws -> TaskReduction {
        guard state.phase == .wait else {
            throw Failure(message: "signal resume requires wait phase")
        }
        var expected = humanResponseSignal
        if let pending = state.pending, !pending.signal.trimmed.isEmpty {
            expected = pending.signal.trimmed
        }
        let signal = rawSignal.trimmed.isEmpty ? expected : rawSignal.trimmed
        guard signal == expected else {
            throw Failure(message: "signal \"\(signal)\" does not satisfy wait for \"\(expected)\"")
        }
        var next = next
        let payload = rawPayload.trimmed
        let question = state.pending?.question.trimmed ?? ""
        let binding = state.pending?.binding.trimmed ?? ""
        if !payload.isEmpty {
            if !binding.isEmpty {
                next.context.bindings = mergeBinding(next.context.bindings, key: binding, value: payload)
            } else {
                next.context.clarifications.append(payload)
            }
        }
        next.context.signals = appendSignalFact(next.context.signals, SignalFact(signal: signal, question: question, binding: binding, payload: payload))
        next.phase = .plan
        let command = TaskCommand.callModel(ModelCommand(
            purpose: "plan",
            input: promptInput(next),
            key: dedupeKey(runID: next.runID, purpose: "plan", version: next.version)
        ))
        next.pending = pending(command)
        return TaskReduction(state: next, commands: [command])
    }

    package static func failFromTimeout(previous state: TaskState, next: TaskState, key rawKey: String) throws -> TaskReduction {
        guard state.phase == .wait else {
            throw Failure(message: "timeout requires wait phase")
        }
        guard let pending = state.pending, !pending.key.trimmed.isEmpty else {
            throw Failure(message: "timeout requires pending key")
        }
        let key = rawKey.trimmed
        guard !key.isEmpty else {
            throw Failure(message: "timeout requires key")
        }
        guard key == pending.key.trimmed else {
            throw Failure(message: "timeout key \"\(key)\" does not match pending key \"\(pending.key.trimmed)\"")
        }
        var next = next
        next.phase = .failed
        let message = pending.question.trimmed.isEmpty ? "wait timed out" : "wait timed out: \(pending.question.trimmed)"
        next.failure = Failure(code: "timeout", message: message)
        return TaskReduction(state: next)
    }
}
