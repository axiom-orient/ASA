import Foundation

public enum TaskPortKind: String, Codable, Sendable, Equatable, CaseIterable {
    case model
    case fileSystem = "file_system"
    case evidence
    case web
    case verification
    case humanSignal = "human_signal"
}

public enum TaskEffectStatus: String, Codable, Sendable, Equatable, CaseIterable {
    case reserved
    case succeeded
    case failed
}

public struct TaskInstant: Codable, Sendable, Equatable, Comparable {
    public var millisecondsSinceUnixEpoch: Int64

    public init(millisecondsSinceUnixEpoch: Int64) {
        self.millisecondsSinceUnixEpoch = millisecondsSinceUnixEpoch
    }

    private enum CodingKeys: String, CodingKey {
        case millisecondsSinceUnixEpoch = "milliseconds_since_unix_epoch"
    }

    public static func < (left: TaskInstant, right: TaskInstant) -> Bool {
        left.millisecondsSinceUnixEpoch < right.millisecondsSinceUnixEpoch
    }
}

public struct TaskEffectRecord: Codable, Sendable, Equatable {
    public var id: String
    public var runID: String
    public var commandKind: String
    public var commandKey: String
    public var port: TaskPortKind
    public var status: TaskEffectStatus
    public var output: String
    public var failure: Failure?
    public var events: [TaskEvent]
    public var attempts: Int
    public var maxAttempts: Int
    public var createdAt: TaskInstant?
    public var updatedAt: TaskInstant?

    public init(
        id: String,
        runID: String,
        commandKind: String,
        commandKey: String,
        port: TaskPortKind,
        status: TaskEffectStatus = .reserved,
        output: String = "",
        failure: Failure? = nil,
        events: [TaskEvent] = [],
        attempts: Int = 0,
        maxAttempts: Int = 0,
        createdAt: TaskInstant? = nil,
        updatedAt: TaskInstant? = nil
    ) {
        self.id = id
        self.runID = runID
        self.commandKind = commandKind
        self.commandKey = commandKey
        self.port = port
        self.status = status
        self.output = output
        self.failure = failure
        self.events = events
        self.attempts = attempts
        self.maxAttempts = maxAttempts
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case runID = "run_id"
        case commandKind = "command_kind"
        case commandKey = "command_key"
        case port
        case status
        case output
        case failure
        case events
        case attempts
        case maxAttempts = "max_attempts"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

public protocol TaskModelPort: Sendable {
    func complete(_ command: ModelCommand) async throws -> ParsedModelOutput
}

public protocol TaskFilePort: Sendable {
    func read(_ command: ReadFileCommand) async throws -> FileSnapshot
    func write(_ command: WriteFileCommand) async throws -> FileSnapshot
    func edit(_ command: EditFileCommand) async throws -> FileSnapshot
    func multiEdit(_ command: MultiEditFileCommand) async throws -> FileSnapshot
}

public protocol TaskEvidencePort: Sendable {
    func read(_ command: ReadEvidenceCommand) async throws -> [String]
    func grep(_ command: GrepEvidenceCommand) async throws -> [String]
    func glob(_ command: GlobEvidenceCommand) async throws -> [String]
    func semanticSearch(_ command: SemanticSearchCommand) async throws -> [String]
}

public protocol TaskWebPort: Sendable {
    func fetch(_ command: WebFetchCommand) async throws -> [String]
    func search(_ command: WebSearchCommand) async throws -> [String]
}

public protocol TaskVerificationPort: Sendable {
    func run(_ command: RunChecksCommand, state: TaskState) async throws -> VerificationReport
}

public protocol TaskHumanSignalPort: Sendable {
    func ask(_ command: AskHumanCommand) async throws
    func wait(_ command: WaitForSignalCommand) async throws
}

public protocol TaskClockPort: Sendable {
    func now() async throws -> TaskInstant
}

public protocol TaskIdentifierPort: Sendable {
    func nextRunID() async throws -> String
    func nextEffectID() async throws -> String
}

public protocol TaskJournalPort: Sendable {
    func append(runID: String, event: TaskEvent, state: TaskState, commands: [TaskCommand]) async throws
    func loadEvents(runID: String) async throws -> [TaskEvent]
    func replayState(runID: String) async throws -> TaskState
    func journalPath(runID: String) async throws -> String
}

public protocol TaskEffectPort: Sendable {
    func reserve(command: TaskCommand, runID: String, effectID: String) async throws -> TaskEffectRecord
    func succeed(record: TaskEffectRecord, output: String) async throws -> TaskEffectRecord
    func succeed(record: TaskEffectRecord, output: String, events: [TaskEvent]) async throws -> TaskEffectRecord
    func fail(record: TaskEffectRecord, failure: Failure) async throws -> TaskEffectRecord
}

public extension TaskEffectPort {
    func succeed(record: TaskEffectRecord, output: String) async throws -> TaskEffectRecord {
        try await succeed(record: record, output: output, events: [])
    }
}

public extension TaskCommand {
    var requiredPort: TaskPortKind {
        switch self {
        case .callModel:
            return .model
        case .readFile, .writeFile, .editFile, .multiEditFile:
            return .fileSystem
        case .readEvidence, .grepEvidence, .globEvidence, .semanticSearch:
            return .evidence
        case .webFetch, .webSearch:
            return .web
        case .runChecks:
            return .verification
        case .askHuman, .waitForSignal:
            return .humanSignal
        }
    }

    func effectRecord(runID: String, id: String) -> TaskEffectRecord {
        TaskEffectRecord(
            id: id,
            runID: runID,
            commandKind: kind,
            commandKey: key,
            port: requiredPort
        )
    }
}

public enum ToolHookEventName: String, Codable, Sendable, Equatable, CaseIterable {
    case preToolUse = "PreToolUse"
    case postToolUse = "PostToolUse"
    case postToolUseFailure = "PostToolUseFailure"
}

public struct ToolHookEvent: Codable, Sendable, Equatable {
    public var runID: String
    public var event: ToolHookEventName
    public var toolName: String
    public var toolInputJSON: String
    public var toolOutputJSON: String
    public var error: String
    public var isInterrupt: Bool
    public var stateVersion: UInt64

    public init(
        runID: String,
        event: ToolHookEventName,
        toolName: String,
        toolInputJSON: String = "",
        toolOutputJSON: String = "",
        error: String = "",
        isInterrupt: Bool = false,
        stateVersion: UInt64 = 0
    ) {
        self.runID = runID
        self.event = event
        self.toolName = toolName
        self.toolInputJSON = toolInputJSON
        self.toolOutputJSON = toolOutputJSON
        self.error = error
        self.isInterrupt = isInterrupt
        self.stateVersion = stateVersion
    }

    private enum CodingKeys: String, CodingKey {
        case runID = "session_id"
        case event = "hook_event_name"
        case toolName = "tool_name"
        case toolInputJSON = "tool_input_json"
        case toolOutputJSON = "tool_output_json"
        case error
        case isInterrupt = "is_interrupt"
        case stateVersion = "state_version"
    }
}

public struct ToolHookResult: Codable, Sendable, Equatable {
    public var block: Bool
    public var message: String

    public init(block: Bool = false, message: String = "") {
        self.block = block
        self.message = message
    }
}

public protocol ToolHookPort: Sendable {
    func beforeToolUse(_ event: ToolHookEvent) async throws -> ToolHookResult
    func afterToolUse(_ event: ToolHookEvent) async throws -> ToolHookResult
    func afterToolUseFailure(_ event: ToolHookEvent) async throws -> ToolHookResult
}

public extension TaskCommand {
    var toolHookName: String? {
        switch self {
        case .readFile, .readEvidence:
            return "Read"
        case .writeFile:
            return "Write"
        case .editFile:
            return "Edit"
        case .multiEditFile:
            return "MultiEdit"
        case .grepEvidence:
            return "Grep"
        case .globEvidence:
            return "Glob"
        case .semanticSearch:
            return "SemanticSearch"
        case .webFetch:
            return "WebFetch"
        case .webSearch:
            return "WebSearch"
        case .callModel, .runChecks, .askHuman, .waitForSignal:
            return nil
        }
    }
}
