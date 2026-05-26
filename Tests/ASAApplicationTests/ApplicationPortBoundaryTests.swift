import Testing
import ASACore
import ASAApplication

@Suite("Core service port boundary")
struct CoreServicePortBoundaryTests {
    @Test func coreServiceRunsWithInMemoryJournalAndEffectPorts() async throws {
        let journal = InMemoryJournalPort()
        let effects = InMemoryEffectPort()
        let service = CoreService(config: CoreServiceConfig(
            journal: journal,
            effects: effects,
            identifiers: SequentialTaskIdentifier(runPrefix: "run", effectPrefix: "effect"),
            interpreter: TaskCommandInterpreter(ports: TaskCommandPorts(
                model: BoundaryFixedModelPort(output: .finalText("memory answer"))
            ))
        ))

        let result = try await service.run(CoreRequest(runID: "memory-run", text: "answer", taskRoot: "/tmp/task"))
        #expect(result.state.phase == .done)
        #expect(result.rendered == "memory answer")
        #expect(result.state.verification?.passed == true)
        #expect(result.journalPath == "memory://journal/memory-run")

        let loaded = try await service.load(runID: "memory-run")
        #expect(loaded.state == result.state)
        #expect(loaded.rendered == result.rendered)
        #expect(try await journal.loadEvents(runID: "memory-run").isEmpty == false)

        let repeated = try await service.run(CoreRequest(runID: " memory-run ", text: " answer ", taskRoot: " /tmp/task "))
        #expect(repeated.state == result.state)
        #expect(repeated.journalPath == "memory://journal/memory-run")
    }
}

private actor InMemoryJournalPort: TaskJournalPort {
    private var eventsByRunID: [String: [TaskEvent]] = [:]
    private var latestStateByRunID: [String: TaskState] = [:]

    func append(runID: String, event: TaskEvent, state: TaskState, commands: [TaskCommand]) async throws {
        eventsByRunID[runID, default: []].append(event)
        latestStateByRunID[runID] = state
    }

    func loadEvents(runID: String) async throws -> [TaskEvent] {
        eventsByRunID[runID] ?? []
    }

    func replayState(runID: String) async throws -> TaskState {
        latestStateByRunID[runID] ?? TaskState()
    }

    func journalPath(runID: String) async throws -> String {
        "memory://journal/\(runID)"
    }
}

private actor InMemoryEffectPort: TaskEffectPort {
    private var recordsByKey: [String: TaskEffectRecord] = [:]

    func reserve(command: TaskCommand, runID: String, effectID: String) async throws -> TaskEffectRecord {
        let key = storageKey(runID: runID, commandKey: command.key)
        if let existing = recordsByKey[key] {
            return existing
        }
        let record = command.effectRecord(runID: runID, id: effectID)
        recordsByKey[key] = record
        return record
    }

    func succeed(record: TaskEffectRecord, output: String, events: [TaskEvent]) async throws -> TaskEffectRecord {
        var next = record
        next.status = .succeeded
        next.output = output
        next.failure = nil
        next.events = events
        recordsByKey[storageKey(runID: next.runID, commandKey: next.commandKey)] = next
        return next
    }

    func fail(record: TaskEffectRecord, failure: Failure) async throws -> TaskEffectRecord {
        var next = record
        next.status = .failed
        next.output = ""
        next.failure = failure
        next.events = []
        recordsByKey[storageKey(runID: next.runID, commandKey: next.commandKey)] = next
        return next
    }

    private func storageKey(runID: String, commandKey: String) -> String {
        "\(runID)\n\(commandKey)"
    }
}

private struct BoundaryFixedModelPort: TaskModelPort {
    var output: ParsedModelOutput

    func complete(_ command: ModelCommand) async throws -> ParsedModelOutput {
        output
    }
}
