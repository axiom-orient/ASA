import Foundation

public enum TaskPhase: String, Codable, Sendable, Equatable {
    case explore
    case plan
    case act
    case verify
    case wait
    case done
    case failed

    public var isTerminal: Bool { self == .done || self == .failed }
}

public struct Goal: Codable, Sendable, Equatable {
    public var text: String

    public init(text: String = "") {
        self.text = text
    }
}

public struct StartInput: Codable, Sendable, Equatable {
    public var runID: String
    public var text: String
    public var taskRoot: String
    public var bindings: [String: String]
    public var userEvidence: [String]
    public var skillBlocks: [String]

    public init(
        runID: String = "",
        text: String = "",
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

public struct SignalFact: Codable, Sendable, Equatable {
    public var signal: String
    public var question: String
    public var binding: String
    public var payload: String

    public init(signal: String, question: String = "", binding: String = "", payload: String = "") {
        self.signal = signal
        self.question = question
        self.binding = binding
        self.payload = payload
    }
}

public struct FileSnapshot: Codable, Sendable, Equatable {
    public var path: String
    public var content: String
    public var digest: String
    public var byteSize: Int
    public var lineCount: Int
    public var compacted: Bool

    public init(
        path: String,
        content: String = "",
        digest: String,
        byteSize: Int = 0,
        lineCount: Int = 0,
        compacted: Bool = false
    ) {
        self.path = path
        self.content = content
        self.digest = digest
        self.byteSize = byteSize
        self.lineCount = lineCount
        self.compacted = compacted
    }

    private enum CodingKeys: String, CodingKey {
        case path
        case content
        case digest
        case byteSize = "byte_size"
        case lineCount = "line_count"
        case compacted
    }
}

public struct TextEdit: Codable, Sendable, Equatable {
    public var oldString: String
    public var newString: String

    public init(oldString: String, newString: String = "") {
        self.oldString = oldString
        self.newString = newString
    }

    private enum CodingKeys: String, CodingKey {
        case oldString = "old_string"
        case newString = "new_string"
    }
}

public enum ActionKind: String, Codable, Sendable, Equatable, CaseIterable {
    case read
    case write
    case edit
    case multiedit
    case evidenceRead = "evidence_read"
    case grep
    case glob
    case semanticSearch = "semantic_search"
    case webFetch = "web_fetch"
    case webSearch = "web_search"

    public static func normalized(_ raw: String) -> ActionKind? {
        switch raw.trimmed {
        case "WebFetch": return .webFetch
        case "WebSearch": return .webSearch
        default: return ActionKind(rawValue: raw.trimmed)
        }
    }
}

public struct ActionProposal: Codable, Sendable, Equatable {
    public var type: ActionKind
    public var path: String
    public var url: String
    public var prompt: String
    public var content: String
    public var oldString: String
    public var newString: String
    public var edits: [TextEdit]
    public var pattern: String
    public var query: String
    public var glob: String
    public var offset: Int
    public var limit: Int

    public init(
        type: ActionKind,
        path: String = "",
        url: String = "",
        prompt: String = "",
        content: String = "",
        oldString: String = "",
        newString: String = "",
        edits: [TextEdit] = [],
        pattern: String = "",
        query: String = "",
        glob: String = "",
        offset: Int = 0,
        limit: Int = 0
    ) {
        self.type = type
        self.path = path
        self.url = url
        self.prompt = prompt
        self.content = content
        self.oldString = oldString
        self.newString = newString
        self.edits = edits
        self.pattern = pattern
        self.query = query
        self.glob = glob
        self.offset = offset
        self.limit = limit
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case path
        case url
        case prompt
        case content
        case oldString = "old_string"
        case newString = "new_string"
        case edits
        case pattern
        case query
        case glob
        case offset
        case limit
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let rawType = try values.decode(String.self, forKey: .type)
        guard let kind = ActionKind.normalized(rawType) else {
            throw DecodingError.dataCorruptedError(forKey: .type, in: values, debugDescription: "unsupported action type \(rawType)")
        }
        self.init(
            type: kind,
            path: try values.decodeIfPresent(String.self, forKey: .path) ?? "",
            url: try values.decodeIfPresent(String.self, forKey: .url) ?? "",
            prompt: try values.decodeIfPresent(String.self, forKey: .prompt) ?? "",
            content: try values.decodeIfPresent(String.self, forKey: .content) ?? "",
            oldString: try values.decodeIfPresent(String.self, forKey: .oldString) ?? "",
            newString: try values.decodeIfPresent(String.self, forKey: .newString) ?? "",
            edits: try values.decodeIfPresent([TextEdit].self, forKey: .edits) ?? [],
            pattern: try values.decodeIfPresent(String.self, forKey: .pattern) ?? "",
            query: try values.decodeIfPresent(String.self, forKey: .query) ?? "",
            glob: try values.decodeIfPresent(String.self, forKey: .glob) ?? "",
            offset: try values.decodeIfPresent(Int.self, forKey: .offset) ?? 0,
            limit: try values.decodeIfPresent(Int.self, forKey: .limit) ?? 0
        )
    }
}

public struct TaskContext: Codable, Sendable, Equatable {
    public var taskRoot: String
    public var bindings: [String: String]
    public var clarifications: [String]
    public var userEvidence: [String]
    public var collectedEvidence: [String]
    public var skillBlocks: [String]
    public var signals: [SignalFact]
    public var files: [FileSnapshot]
    public var lastOutput: String

    public init(
        taskRoot: String = "",
        bindings: [String: String] = [:],
        clarifications: [String] = [],
        userEvidence: [String] = [],
        collectedEvidence: [String] = [],
        skillBlocks: [String] = [],
        signals: [SignalFact] = [],
        files: [FileSnapshot] = [],
        lastOutput: String = ""
    ) {
        self.taskRoot = taskRoot
        self.bindings = bindings
        self.clarifications = clarifications
        self.userEvidence = userEvidence
        self.collectedEvidence = collectedEvidence
        self.skillBlocks = skillBlocks
        self.signals = signals
        self.files = files
        self.lastOutput = lastOutput
    }

    private enum CodingKeys: String, CodingKey {
        case taskRoot = "task_root"
        case bindings
        case clarifications
        case userEvidence = "user_evidence"
        case collectedEvidence = "collected_evidence"
        case skillBlocks = "skill_blocks"
        case signals
        case files
        case lastOutput = "last_output"
    }
}

public struct Plan: Codable, Sendable, Equatable {
    public var summary: String
    public var steps: [String]
    public var questions: [String]
    public var waitSignal: String
    public var waitBinding: String
    public var waitTimeout: String

    public init(
        summary: String = "",
        steps: [String] = [],
        questions: [String] = [],
        waitSignal: String = "",
        waitBinding: String = "",
        waitTimeout: String = ""
    ) {
        self.summary = summary
        self.steps = steps
        self.questions = questions
        self.waitSignal = waitSignal
        self.waitBinding = waitBinding
        self.waitTimeout = waitTimeout
    }

    private enum CodingKeys: String, CodingKey {
        case summary
        case steps
        case questions
        case waitSignal = "wait_signal"
        case waitBinding = "wait_binding"
        case waitTimeout = "wait_timeout"
    }
}

public struct PendingCommand: Codable, Sendable, Equatable {
    public var kind: String
    public var key: String
    public var signal: String
    public var question: String
    public var binding: String

    public init(kind: String, key: String, signal: String = "", question: String = "", binding: String = "") {
        self.kind = kind
        self.key = key
        self.signal = signal
        self.question = question
        self.binding = binding
    }
}

public struct TaskResult: Codable, Sendable, Equatable {
    public var output: String

    public init(output: String) {
        self.output = output
    }
}

public struct Failure: Codable, Sendable, Equatable, Error, LocalizedError {
    public var code: String
    public var message: String

    public init(code: String = "", message: String) {
        self.code = code
        self.message = message
    }

    public var errorDescription: String? {
        message
    }
}

public struct Check: Codable, Sendable, Equatable {
    public var name: String

    public init(name: String) {
        self.name = name
    }
}

public struct CheckResult: Codable, Sendable, Equatable {
    public var name: String
    public var passed: Bool
    public var output: String

    public init(name: String, passed: Bool, output: String = "") {
        self.name = name
        self.passed = passed
        self.output = output
    }
}

public struct VerificationReport: Codable, Sendable, Equatable {
    public var passed: Bool
    public var summary: String
    public var checks: [CheckResult]

    public init(passed: Bool, summary: String = "", checks: [CheckResult] = []) {
        self.passed = passed
        self.summary = summary
        self.checks = checks
    }
}

public struct PromptInput: Codable, Sendable, Equatable {
    public var goal: String
    public var taskRoot: String
    public var planSummary: String
    public var planSteps: [String]
    public var bindings: [String: String]
    public var clarifications: [String]
    public var userEvidence: [String]
    public var collectedEvidence: [String]
    public var skillBlocks: [String]
    public var signals: [SignalFact]
    public var files: [FileSnapshot]
    public var lastOutput: String

    public init(
        goal: String = "",
        taskRoot: String = "",
        planSummary: String = "",
        planSteps: [String] = [],
        bindings: [String: String] = [:],
        clarifications: [String] = [],
        userEvidence: [String] = [],
        collectedEvidence: [String] = [],
        skillBlocks: [String] = [],
        signals: [SignalFact] = [],
        files: [FileSnapshot] = [],
        lastOutput: String = ""
    ) {
        self.goal = goal
        self.taskRoot = taskRoot
        self.planSummary = planSummary
        self.planSteps = planSteps
        self.bindings = bindings
        self.clarifications = clarifications
        self.userEvidence = userEvidence
        self.collectedEvidence = collectedEvidence
        self.skillBlocks = skillBlocks
        self.signals = signals
        self.files = files
        self.lastOutput = lastOutput
    }

    private enum CodingKeys: String, CodingKey {
        case goal
        case taskRoot = "task_root"
        case planSummary = "plan_summary"
        case planSteps = "plan_steps"
        case bindings
        case clarifications
        case userEvidence = "user_evidence"
        case collectedEvidence = "collected_evidence"
        case skillBlocks = "skill_blocks"
        case signals
        case files
        case lastOutput = "last_output"
    }
}

public struct ModelCommand: Codable, Sendable, Equatable {
    public var purpose: String
    public var input: PromptInput
    public var key: String
    public var timeoutMilliseconds: Int

    public init(purpose: String, input: PromptInput, key: String, timeoutMilliseconds: Int = 0) {
        self.purpose = purpose
        self.input = input
        self.key = key
        self.timeoutMilliseconds = max(0, timeoutMilliseconds)
    }

    private enum CodingKeys: String, CodingKey {
        case purpose
        case input
        case key
        case timeoutMilliseconds = "timeout_milliseconds"
    }
}

public struct ReadFileCommand: Codable, Sendable, Equatable {
    public var path: String
    public var key: String

    public init(path: String, key: String) {
        self.path = path
        self.key = key
    }
}

public struct WriteFileCommand: Codable, Sendable, Equatable {
    public var path: String
    public var content: String
    public var key: String

    public init(path: String, content: String, key: String) {
        self.path = path
        self.content = content
        self.key = key
    }
}

public struct EditFileCommand: Codable, Sendable, Equatable {
    public var path: String
    public var oldString: String
    public var newString: String
    public var key: String

    public init(path: String, oldString: String, newString: String, key: String) {
        self.path = path
        self.oldString = oldString
        self.newString = newString
        self.key = key
    }

    private enum CodingKeys: String, CodingKey {
        case path
        case oldString = "old_string"
        case newString = "new_string"
        case key
    }
}

public struct MultiEditFileCommand: Codable, Sendable, Equatable {
    public var path: String
    public var edits: [TextEdit]
    public var key: String

    public init(path: String, edits: [TextEdit], key: String) {
        self.path = path
        self.edits = edits
        self.key = key
    }
}

public struct ReadEvidenceCommand: Codable, Sendable, Equatable {
    public var path: String
    public var offset: Int
    public var limit: Int
    public var key: String

    public init(path: String, offset: Int = 0, limit: Int = 0, key: String) {
        self.path = path
        self.offset = offset
        self.limit = limit
        self.key = key
    }
}

public struct GrepEvidenceCommand: Codable, Sendable, Equatable {
    public var pattern: String
    public var glob: String
    public var key: String

    public init(pattern: String, glob: String = "", key: String) {
        self.pattern = pattern
        self.glob = glob
        self.key = key
    }
}

public struct GlobEvidenceCommand: Codable, Sendable, Equatable {
    public var pattern: String
    public var key: String

    public init(pattern: String, key: String) {
        self.pattern = pattern
        self.key = key
    }
}

public struct SemanticSearchCommand: Codable, Sendable, Equatable {
    public var query: String
    public var glob: String
    public var limit: Int
    public var key: String

    public init(query: String, glob: String = "", limit: Int = 0, key: String) {
        self.query = query
        self.glob = glob
        self.limit = limit
        self.key = key
    }
}

public struct WebFetchCommand: Codable, Sendable, Equatable {
    public var url: String
    public var prompt: String
    public var key: String

    public init(url: String, prompt: String = "", key: String) {
        self.url = url
        self.prompt = prompt
        self.key = key
    }
}

public struct WebSearchCommand: Codable, Sendable, Equatable {
    public var query: String
    public var limit: Int
    public var key: String

    public init(query: String, limit: Int = 0, key: String) {
        self.query = query
        self.limit = limit
        self.key = key
    }
}

public struct RunChecksCommand: Codable, Sendable, Equatable {
    public var suite: [Check]
    public var key: String

    public init(suite: [Check], key: String) {
        self.suite = suite
        self.key = key
    }
}

public struct AskHumanCommand: Codable, Sendable, Equatable {
    public var question: String
    public var binding: String
    public var options: [String]
    public var key: String

    public init(question: String, binding: String = "", options: [String] = [], key: String) {
        self.question = question
        self.binding = binding
        self.options = options
        self.key = key
    }
}

public struct WaitForSignalCommand: Codable, Sendable, Equatable {
    public var signal: String
    public var binding: String
    public var key: String

    public init(signal: String, binding: String = "", key: String) {
        self.signal = signal
        self.binding = binding
        self.key = key
    }
}

public enum TaskCommand: Codable, Sendable, Equatable {
    case callModel(ModelCommand)
    case readFile(ReadFileCommand)
    case writeFile(WriteFileCommand)
    case editFile(EditFileCommand)
    case multiEditFile(MultiEditFileCommand)
    case readEvidence(ReadEvidenceCommand)
    case grepEvidence(GrepEvidenceCommand)
    case globEvidence(GlobEvidenceCommand)
    case semanticSearch(SemanticSearchCommand)
    case webFetch(WebFetchCommand)
    case webSearch(WebSearchCommand)
    case runChecks(RunChecksCommand)
    case askHuman(AskHumanCommand)
    case waitForSignal(WaitForSignalCommand)

    public var kind: String {
        switch self {
        case .callModel: return "task.call_model"
        case .readFile: return "task.read_file"
        case .writeFile: return "task.write_file"
        case .editFile: return "task.edit_file"
        case .multiEditFile: return "task.multi_edit_file"
        case .readEvidence: return "task.read_evidence"
        case .grepEvidence: return "task.grep_evidence"
        case .globEvidence: return "task.glob_evidence"
        case .semanticSearch: return "task.semantic_search"
        case .webFetch: return "task.web_fetch"
        case .webSearch: return "task.web_search"
        case .runChecks: return "task.run_checks"
        case .askHuman: return "task.ask_human"
        case .waitForSignal: return "task.wait_for_signal"
        }
    }

    public var key: String {
        switch self {
        case .callModel(let command): return command.key
        case .readFile(let command): return command.key
        case .writeFile(let command): return command.key
        case .editFile(let command): return command.key
        case .multiEditFile(let command): return command.key
        case .readEvidence(let command): return command.key
        case .grepEvidence(let command): return command.key
        case .globEvidence(let command): return command.key
        case .semanticSearch(let command): return command.key
        case .webFetch(let command): return command.key
        case .webSearch(let command): return command.key
        case .runChecks(let command): return command.key
        case .askHuman(let command): return command.key
        case .waitForSignal(let command): return command.key
        }
    }
}

public struct TaskState: Codable, Sendable, Equatable {
    public var runID: String
    public var start: StartInput?
    public var goal: Goal
    public var phase: TaskPhase
    public var context: TaskContext
    public var plan: Plan?
    public var pending: PendingCommand?
    public var result: TaskResult?
    public var failure: Failure?
    public var verification: VerificationReport?
    public var version: UInt64

    public init(
        runID: String = "",
        start: StartInput? = nil,
        goal: Goal = Goal(),
        phase: TaskPhase = .explore,
        context: TaskContext = TaskContext(),
        plan: Plan? = nil,
        pending: PendingCommand? = nil,
        result: TaskResult? = nil,
        failure: Failure? = nil,
        verification: VerificationReport? = nil,
        version: UInt64 = 0
    ) {
        self.runID = runID
        self.start = start
        self.goal = goal
        self.phase = phase
        self.context = context
        self.plan = plan
        self.pending = pending
        self.result = result
        self.failure = failure
        self.verification = verification
        self.version = version
    }

    private enum CodingKeys: String, CodingKey {
        case runID = "run_id"
        case start
        case goal
        case phase
        case context
        case plan
        case pending
        case result
        case failure
        case verification
        case version
    }

    public var isTerminal: Bool { phase.isTerminal }
}

public enum TaskEvent: Codable, Sendable, Equatable {
    case start(StartInput)
    case planProposed(Plan)
    case actionProposed(ActionProposal)
    case fileRead(FileSnapshot)
    case fileWritten(FileSnapshot)
    case fileEdited(before: FileSnapshot, after: FileSnapshot)
    case fileMultiEdited(before: FileSnapshot, after: FileSnapshot, applied: Int)
    case evidenceCollected(source: String, items: [String])
    case humanResponded(String)
    case signalReceived(signal: String, payload: String)
    case timeoutFired(key: String)
    case executionCompleted(String)
    case verificationReported(VerificationReport)
    case failed(Failure)
}

public struct TaskReduction: Sendable, Equatable {
    public var state: TaskState
    public var commands: [TaskCommand]

    public init(state: TaskState, commands: [TaskCommand] = []) {
        self.state = state
        self.commands = commands
    }
}

public enum ParsedModelOutput: Codable, Sendable, Equatable {
    case action(ActionProposal)
    case finalText(String)
}

extension String {
    package var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }

    package func trimmedPrefix(_ prefix: String) -> String {
        hasPrefix(prefix) ? String(dropFirst(prefix.count)) : self
    }

    package var normalizedFactText: String {
        lowercased()
            .map { character in
                (character.isLetter || character.isNumber) ? character : " "
            }
            .reduce(into: "") { output, character in output.append(character) }
            .split(separator: " ")
            .joined(separator: " ")
            .trimmed
    }
}

extension Array where Element: Hashable {
    package func uniquedPreservingOrder() -> [Element] {
        var output: [Element] = []
        var seen: Set<Element> = []
        for value in self where !seen.contains(value) {
            seen.insert(value)
            output.append(value)
        }
        return output
    }
}

extension Array where Element == String {
    package func compacted() -> [String] {
        map(\.trimmed).filter { !$0.isEmpty }
    }
}
