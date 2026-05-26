import Foundation
import Testing
@testable import ASACore

@Test func everyCommandDeclaresBoundaryPortAndStableKey() {
    let state = TaskState(runID: "run-1", goal: Goal(text: "inspect"), context: TaskContext(lastOutput: "done"))
    let commands: [(TaskCommand, TaskPortKind)] = [
        (.callModel(ModelCommand(purpose: "plan", input: PromptInput(goal: "inspect"), key: "model-1")), .model),
        (.readFile(ReadFileCommand(path: "README.md", key: "read-1")), .fileSystem),
        (.writeFile(WriteFileCommand(path: "README.md", content: "x", key: "write-1")), .fileSystem),
        (.editFile(EditFileCommand(path: "README.md", oldString: "a", newString: "b", key: "edit-1")), .fileSystem),
        (.multiEditFile(MultiEditFileCommand(path: "README.md", edits: [TextEdit(oldString: "a", newString: "b")], key: "multi-1")), .fileSystem),
        (.readEvidence(ReadEvidenceCommand(path: "README.md", key: "evidence-1")), .evidence),
        (.grepEvidence(GrepEvidenceCommand(pattern: "NEEDLE", glob: "Sources/**/*.swift", key: "grep-1")), .evidence),
        (.globEvidence(GlobEvidenceCommand(pattern: "Sources/**/*.swift", key: "glob-1")), .evidence),
        (.semanticSearch(SemanticSearchCommand(query: "runtime", key: "semantic-1")), .evidence),
        (.webFetch(WebFetchCommand(url: "https://example.com", key: "fetch-1")), .web),
        (.webSearch(WebSearchCommand(query: "runtime", key: "search-1")), .web),
        (.runChecks(RunChecksCommand(suite: TaskReducer.defaultChecks(for: state), key: "verify-1")), .verification),
        (.askHuman(AskHumanCommand(question: "Proceed?", key: "ask-1")), .humanSignal),
        (.waitForSignal(WaitForSignalCommand(signal: "done", key: "wait-1")), .humanSignal)
    ]

    for (command, expectedPort) in commands {
        #expect(command.requiredPort == expectedPort, Comment(rawValue: command.kind))
        #expect(!command.key.isEmpty, Comment(rawValue: command.kind))
    }
}

@Test func effectRecordUsesCommandBoundaryAndRoundTripsThroughJSON() throws {
    let command = TaskCommand.readFile(ReadFileCommand(path: "README.md", key: "read-1"))
    let record = command.effectRecord(runID: "run-1", id: "effect-1")
    #expect(record.commandKind == "task.read_file")
    #expect(record.commandKey == "read-1")
    #expect(record.port == .fileSystem)
    #expect(record.status == .reserved)

    let encoded = try JSONEncoder().encode(record)
    let decoded = try JSONDecoder().decode(TaskEffectRecord.self, from: encoded)
    #expect(decoded == record)
}

@Test func clockAndIdentifierPortsCanBeImplementedByValueTypes() async throws {
    struct ClockProbe: TaskClockPort {
        var instant: TaskInstant
        func now() async throws -> TaskInstant { instant }
    }

    struct IdentifierProbe: TaskIdentifierPort {
        var runID: String
        var effectID: String
        func nextRunID() async throws -> String { runID }
        func nextEffectID() async throws -> String { effectID }
    }

    let clock = ClockProbe(instant: TaskInstant(millisecondsSinceUnixEpoch: 1_700_000_000_000))
    let identifier = IdentifierProbe(runID: "run-1", effectID: "effect-1")

    let now = try await clock.now()
    let runID = try await identifier.nextRunID()
    let effectID = try await identifier.nextEffectID()

    #expect(now == TaskInstant(millisecondsSinceUnixEpoch: 1_700_000_000_000))
    #expect(runID == "run-1")
    #expect(effectID == "effect-1")
}

@Test func journalPortTransfersEventsWithoutOwningReduction() async throws {
    struct JournalProbe: TaskJournalPort {
        var events: [TaskEvent]
        func append(runID: String, event: TaskEvent, state: TaskState, commands: [TaskCommand]) async throws {}
        func loadEvents(runID: String) async throws -> [TaskEvent] { events }
        func replayState(runID: String) async throws -> TaskState { try TaskReducer.replay(events) }
        func journalPath(runID: String) async throws -> String { "/tmp/\(runID).jsonl" }
    }

    let event = TaskEvent.start(StartInput(runID: "run-1", text: "inspect"))
    let journal = JournalProbe(events: [event])
    let events = try await journal.loadEvents(runID: "run-1")
    #expect(events == [event])
}

@Test func effectPortStatusTransitionsAreValueResults() async throws {
    struct EffectProbe: TaskEffectPort {
        func reserve(command: TaskCommand, runID: String, effectID: String) async throws -> TaskEffectRecord {
            command.effectRecord(runID: runID, id: effectID)
        }

        func succeed(record: TaskEffectRecord, output: String, events: [TaskEvent]) async throws -> TaskEffectRecord {
            var next = record
            next.status = .succeeded
            next.output = output
            next.failure = nil
            next.events = events
            return next
        }

        func fail(record: TaskEffectRecord, failure: Failure) async throws -> TaskEffectRecord {
            var next = record
            next.status = .failed
            next.output = ""
            next.failure = failure
            return next
        }
    }

    let port = EffectProbe()
    let command = TaskCommand.webSearch(WebSearchCommand(query: "runtime", key: "web-1"))
    let reserved = try await port.reserve(command: command, runID: "run-1", effectID: "effect-1")
    let succeeded = try await port.succeed(record: reserved, output: "ok")
    let failed = try await port.fail(record: reserved, failure: Failure(code: "denied", message: "disabled"))

    #expect(reserved.status == .reserved)
    #expect(succeeded.status == .succeeded)
    #expect(succeeded.output == "ok")
    #expect(failed.status == .failed)
    #expect(failed.failure?.code == "denied")
}
