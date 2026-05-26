import Foundation
import ASACore

public struct CoreRequest: Codable, Sendable, Equatable {
    public var runID: String
    public var text: String
    public var taskRoot: String
    public var bindings: [String: String]
    public var userEvidence: [String]
    public var skillBlocks: [String]

    public init(
        runID: String = "",
        text: String,
        taskRoot: String = "",
        bindings: [String: String] = [:],
        userEvidence: [String] = [],
        skillBlocks: [String] = []
    ) {
        self.runID = runID
        self.text = text
        self.taskRoot = taskRoot
        self.bindings = bindings
        self.userEvidence = userEvidence
        self.skillBlocks = skillBlocks
    }

    private enum CodingKeys: String, CodingKey {
        case runID = "run_id"
        case text
        case taskRoot = "task_root"
        case bindings
        case userEvidence = "user_evidence"
        case skillBlocks = "skill_blocks"
    }
}


public struct CoreSignalRequest: Codable, Sendable, Equatable {
    public var runID: String
    public var signal: String
    public var response: String
    public var payload: String
    public var key: String

    public init(runID: String, signal: String = "", response: String = "", payload: String = "", key: String = "") {
        self.runID = runID
        self.signal = signal
        self.response = response
        self.payload = payload
        self.key = key
    }

    private enum CodingKeys: String, CodingKey {
        case runID = "run_id"
        case signal
        case response
        case payload
        case key
    }
}

public struct CoreTimeoutRequest: Codable, Sendable, Equatable {
    public var runID: String
    public var key: String

    public init(runID: String, key: String) {
        self.runID = runID
        self.key = key
    }

    private enum CodingKeys: String, CodingKey {
        case runID = "run_id"
        case key
    }
}

public struct CoreResult: Codable, Sendable, Equatable {
    public var runID: String
    public var state: TaskState
    public var rendered: String
    public var journalPath: String

    public init(runID: String, state: TaskState, rendered: String = "", journalPath: String = "") {
        self.runID = runID
        self.state = state
        self.rendered = rendered
        self.journalPath = journalPath
    }

    private enum CodingKeys: String, CodingKey {
        case runID = "run_id"
        case state
        case rendered
        case journalPath = "journal_path"
    }
}


public struct CoreEventFrame: Codable, Sendable, Equatable {
    public var runID: String
    public var event: TaskEvent
    public var state: TaskState
    public var commands: [TaskCommand]

    public init(runID: String, event: TaskEvent, state: TaskState, commands: [TaskCommand] = []) {
        self.runID = runID
        self.event = event
        self.state = state
        self.commands = commands
    }

    private enum CodingKeys: String, CodingKey {
        case runID = "run_id"
        case event
        case state
        case commands
    }
}

public struct CoreServiceConfig: Sendable {
    public var journal: any TaskJournalPort
    public var effects: any TaskEffectPort
    public var identifiers: any TaskIdentifierPort
    public var interpreter: TaskCommandInterpreter
    public var toolHooks: (any ToolHookPort)?
    public var eventHandler: (@Sendable (CoreEventFrame) async -> Void)?
    public var maxTransitions: Int

    public init(
        journal: any TaskJournalPort,
        effects: any TaskEffectPort,
        identifiers: any TaskIdentifierPort,
        interpreter: TaskCommandInterpreter,
        toolHooks: (any ToolHookPort)? = nil,
        eventHandler: (@Sendable (CoreEventFrame) async -> Void)? = nil,
        maxTransitions: Int = 32
    ) {
        self.journal = journal
        self.effects = effects
        self.identifiers = identifiers
        self.interpreter = interpreter
        self.toolHooks = toolHooks
        self.eventHandler = eventHandler
        self.maxTransitions = max(1, maxTransitions)
    }
}

public actor CoreService {
    private let config: CoreServiceConfig

    public init(config: CoreServiceConfig) {
        self.config = config
    }

    public func run(_ request: CoreRequest) async throws -> CoreResult {
        let runID = try await normalizedRunID(request.runID)
        let input = StartInput(
            runID: runID,
            text: request.text,
            taskRoot: request.taskRoot,
            bindings: request.bindings,
            userEvidence: request.userEvidence,
            skillBlocks: request.skillBlocks
        )
        let existing = try await config.journal.replayState(runID: runID)
        if existing.version > 0 {
            try ensureRunInputMatchesExisting(input, existing: existing, runID: runID)
            return try await result(runID: runID, state: existing)
        }
        let state = try await advance(runID: runID, initialState: TaskState(), initialEvents: [.start(input)])
        return try await result(runID: runID, state: state)
    }

    public func load(runID: String) async throws -> CoreResult {
        let cleanRunID = try requireNonEmpty(runID, field: "run id")
        let state = try await config.journal.replayState(runID: cleanRunID)
        return try await result(runID: cleanRunID, state: state)
    }



    public func signal(_ request: CoreSignalRequest) async throws -> CoreResult {
        let runID = try requireNonEmpty(request.runID, field: "run id")
        let existing = try await config.journal.replayState(runID: runID)
        try ensureWaitingState(existing, runID: runID)
        let signal = normalizedSignal(request.signal, pending: existing.pending)
        let event = try signalEvent(signal: signal, request: request)
        let state = try await advance(runID: runID, initialState: existing, initialEvents: [event])
        return try await result(runID: runID, state: state)
    }

    public func timeout(_ request: CoreTimeoutRequest) async throws -> CoreResult {
        let runID = try requireNonEmpty(request.runID, field: "run id")
        let key = try requireNonEmpty(request.key, field: "timeout key")
        let existing = try await config.journal.replayState(runID: runID)
        try ensureWaitingState(existing, runID: runID)
        guard let pending = existing.pending, !pending.key.trimmedForApplication.isEmpty else {
            throw Failure(code: "timeout_missing_pending", message: "waiting run has no pending key")
        }
        guard pending.key.trimmedForApplication == key else {
            throw Failure(code: "timeout_key_mismatch", message: "timeout key does not match waiting run")
        }
        let state = try await advance(runID: runID, initialState: existing, initialEvents: [.timeoutFired(key: key)])
        return try await result(runID: runID, state: state)
    }

    public func journalPath(runID: String) async throws -> String {
        try await config.journal.journalPath(runID: requireNonEmpty(runID, field: "run id"))
    }

    private func advance(runID: String, initialState: TaskState, initialEvents: [TaskEvent]) async throws -> TaskState {
        var state = initialState
        var queue = initialEvents
        var transitions = 0
        while !queue.isEmpty {
            transitions += 1
            if transitions > config.maxTransitions {
                throw Failure(code: "transition_limit_exceeded", message: "task exceeded \(config.maxTransitions) transitions")
            }
            let event = queue.removeFirst()
            let reduction = try TaskReducer.reduce(state, event)
            state = reduction.state
            try await config.journal.append(runID: runID, event: event, state: state, commands: reduction.commands)
            if let eventHandler = config.eventHandler {
                await eventHandler(CoreEventFrame(runID: runID, event: event, state: state, commands: reduction.commands))
            }
            for command in reduction.commands {
                let events = try await execute(command, runID: runID, state: state)
                queue.append(contentsOf: events)
            }
            if state.phase == .wait || state.phase.isTerminal {
                break
            }
        }
        return state
    }

    private func execute(_ command: TaskCommand, runID: String, state: TaskState) async throws -> [TaskEvent] {
        let effectID = try await config.identifiers.nextEffectID()
        let record = try await config.effects.reserve(command: command, runID: runID, effectID: effectID)
        if record.status == .succeeded {
            return record.events
        }
        if record.status == .failed {
            return [.failed(record.failure ?? Failure(code: "effect_failed", message: "effect retry limit reached"))]
        }
        do {
            if let blocked = try await beforeToolUse(command, runID: runID, state: state) {
                _ = try await config.effects.succeed(record: record, output: eventOutput(blocked), events: blocked)
                return blocked
            }
            let events = try await config.interpreter.interpret(command, state: state)
            let finalEvents = try await afterToolUse(command, runID: runID, state: state, events: events)
            _ = try await config.effects.succeed(record: record, output: eventOutput(finalEvents), events: finalEvents)
            return finalEvents
        } catch let failure as Failure {
            let events = try await afterToolUseFailure(command, runID: runID, state: state, failure: failure)
            _ = try await config.effects.fail(record: record, failure: failure)
            return events
        } catch {
            let failure = Failure(code: "command_failed", message: error.localizedDescription)
            let events = try await afterToolUseFailure(command, runID: runID, state: state, failure: failure)
            _ = try await config.effects.fail(record: record, failure: failure)
            return events
        }
    }


    private func beforeToolUse(_ command: TaskCommand, runID: String, state: TaskState) async throws -> [TaskEvent]? {
        guard let hooks = config.toolHooks, let toolName = command.toolHookName else { return nil }
        let event = ToolHookEvent(
            runID: runID,
            event: .preToolUse,
            toolName: toolName,
            toolInputJSON: try encodeJSONString(command),
            stateVersion: state.version
        )
        let result = try await hooks.beforeToolUse(event)
        guard result.block else { return nil }
        return [.failed(hookBlockedFailure(result.message))]
    }

    private func afterToolUse(_ command: TaskCommand, runID: String, state: TaskState, events: [TaskEvent]) async throws -> [TaskEvent] {
        guard let hooks = config.toolHooks, let toolName = command.toolHookName else { return events }
        let event = ToolHookEvent(
            runID: runID,
            event: .postToolUse,
            toolName: toolName,
            toolInputJSON: try encodeJSONString(command),
            toolOutputJSON: try encodeJSONString(events),
            stateVersion: state.version
        )
        let result = try await hooks.afterToolUse(event)
        guard result.block else { return events }
        return [.failed(hookBlockedFailure(result.message))]
    }

    private func afterToolUseFailure(_ command: TaskCommand, runID: String, state: TaskState, failure: Failure) async throws -> [TaskEvent] {
        guard let hooks = config.toolHooks, let toolName = command.toolHookName else { return [.failed(failure)] }
        let event = ToolHookEvent(
            runID: runID,
            event: .postToolUseFailure,
            toolName: toolName,
            toolInputJSON: try encodeJSONString(command),
            error: failure.message,
            stateVersion: state.version
        )
        let result = try await hooks.afterToolUseFailure(event)
        if result.block {
            return [.failed(hookBlockedFailure(result.message))]
        }
        if result.message.trimmedForApplication.isEmpty {
            return [.failed(failure)]
        }
        return [.failed(Failure(code: failure.code, message: result.message.trimmedForApplication))]
    }

    private func hookBlockedFailure(_ message: String) -> Failure {
        let clean = message.trimmedForApplication
        return Failure(code: "tool_hook_blocked", message: clean.isEmpty ? "tool hook blocked execution" : clean)
    }

    private func encodeJSONString<Value: Encodable>(_ value: Value) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(data: try encoder.encode(value), encoding: .utf8) ?? ""
    }

    private func normalizedRunID(_ raw: String) async throws -> String {
        let trimmed = raw.trimmedForApplication
        if !trimmed.isEmpty { return trimmed }
        return try await config.identifiers.nextRunID()
    }

    private func ensureRunInputMatchesExisting(_ input: StartInput, existing: TaskState, runID: String) throws {
        let original = TaskReducer.stateStartInput(existing)
        guard TaskReducer.startInputsEqual(original, input) else {
            throw Failure(code: "run_id_conflict", message: "run id \"\(runID)\" already exists with different start input")
        }
    }


    private func ensureWaitingState(_ state: TaskState, runID: String) throws {
        if state.version == 0 {
            throw Failure(code: "run_not_found", message: "run \"\(runID)\" not found")
        }
        if state.phase != .wait {
            throw Failure(code: "run_not_waiting", message: "run \"\(runID)\" is not waiting")
        }
    }

    private func normalizedSignal(_ raw: String, pending: PendingCommand?) -> String {
        let signal = raw.trimmedForApplication
        if !signal.isEmpty { return signal }
        if let pendingSignal = pending?.signal.trimmedForApplication, !pendingSignal.isEmpty {
            return pendingSignal
        }
        return TaskReducer.humanResponseSignal
    }

    private func signalEvent(signal: String, request: CoreSignalRequest) throws -> TaskEvent {
        if signal == TaskReducer.humanResponseSignal || signal.isEmpty {
            let value = request.response.trimmedForApplication.isEmpty ? request.payload.trimmedForApplication : request.response.trimmedForApplication
            if value.isEmpty {
                throw Failure(code: "signal_response_required", message: "response is required")
            }
            return .humanResponded(value)
        }
        let payload = request.payload.trimmedForApplication.isEmpty ? request.response.trimmedForApplication : request.payload.trimmedForApplication
        if payload.isEmpty && request.key.trimmedForApplication.isEmpty {
            throw Failure(code: "signal_payload_required", message: "signal \"\(signal)\" requires payload or key context")
        }
        return .signalReceived(signal: signal, payload: payload)
    }

    private func result(runID: String, state: TaskState) async throws -> CoreResult {
        CoreResult(
            runID: runID,
            state: state,
            rendered: render(state),
            journalPath: try await config.journal.journalPath(runID: runID)
        )
    }

    private func render(_ state: TaskState) -> String {
        if let failure = state.failure {
            return failure.message
        }
        if let result = state.result {
            return result.output
        }
        return state.context.lastOutput
    }

    private func eventOutput(_ events: [TaskEvent]) -> String {
        events.map(eventLine).joined(separator: "\n")
    }

    private func eventLine(_ event: TaskEvent) -> String {
        switch event {
        case .start(let input): return "start:\(input.runID)"
        case .planProposed(let plan): return "plan:\(plan.summary)"
        case .actionProposed(let action): return "action:\(action.type.rawValue)"
        case .fileRead(let file): return "file_read:\(file.path)"
        case .fileWritten(let file): return "file_written:\(file.path)"
        case .fileEdited(_, let after): return "file_edited:\(after.path)"
        case .fileMultiEdited(_, let after, let applied): return "file_multiedited:\(after.path):\(applied)"
        case .evidenceCollected(let source, let items): return "evidence:\(source):\(items.count)"
        case .humanResponded: return "human_responded"
        case .signalReceived(let signal, _): return "signal:\(signal)"
        case .timeoutFired(let key): return "timeout:\(key)"
        case .executionCompleted: return "execution_completed"
        case .verificationReported(let report): return "verification:\(report.passed)"
        case .failed(let failure): return "failed:\(failure.code)"
        }
    }

    private func requireNonEmpty(_ value: String, field: String) throws -> String {
        let trimmed = value.trimmedForApplication
        if trimmed.isEmpty { throw Failure(code: "invalid_request", message: "\(field) is required") }
        return trimmed
    }
}

public actor SequentialTaskIdentifier: TaskIdentifierPort {
    private var runIndex: UInt64
    private var effectIndex: UInt64
    private let runPrefix: String
    private let effectPrefix: String

    public init(runPrefix: String = "run", effectPrefix: String = "effect", startAt: UInt64 = 0) {
        self.runIndex = startAt
        self.effectIndex = startAt
        self.runPrefix = runPrefix.trimmedForApplication.isEmpty ? "run" : runPrefix.trimmedForApplication
        self.effectPrefix = effectPrefix.trimmedForApplication.isEmpty ? "effect" : effectPrefix.trimmedForApplication
    }

    public func nextRunID() async throws -> String {
        runIndex += 1
        return "\(runPrefix)-\(runIndex)"
    }

    public func nextEffectID() async throws -> String {
        effectIndex += 1
        return "\(effectPrefix)-\(effectIndex)"
    }
}
