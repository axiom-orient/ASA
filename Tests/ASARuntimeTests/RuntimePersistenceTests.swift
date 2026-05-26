import Foundation
import Testing
import ASACore
import ASARuntime

private func tempDirectory(_ name: String = #function) throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("ASA-")
        .appendingPathComponent(name)
        .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private let fixedClock = FixedTaskClock(TaskInstant(millisecondsSinceUnixEpoch: 1_762_000_000_000))

@Test func taskEventsRoundTripThroughJSON() throws {
    let events: [TaskEvent] = [
        .start(StartInput(runID: "r1", text: "goal", taskRoot: "/tmp/root", bindings: ["a": "b"], userEvidence: ["Fact: one"])),
        .planProposed(Plan(summary: "plan", steps: ["step"], questions: ["q?"], waitSignal: "sig", waitBinding: "answer")),
        .actionProposed(ActionProposal(type: .edit, path: "a.txt", oldString: "old", newString: "new")),
        .fileRead(FileSnapshot(path: "a.txt", content: "body", digest: "d", byteSize: 4, lineCount: 1)),
        .fileEdited(before: FileSnapshot(path: "a.txt", digest: "old"), after: FileSnapshot(path: "a.txt", digest: "new")),
        .fileMultiEdited(before: FileSnapshot(path: "a.txt", digest: "old"), after: FileSnapshot(path: "a.txt", digest: "new"), applied: 2),
        .evidenceCollected(source: "grep", items: ["A: B"]),
        .signalReceived(signal: "sig", payload: "value"),
        .timeoutFired(key: "r1:wait:1"),
        .executionCompleted("done"),
        .verificationReported(VerificationReport(passed: true, summary: "ok")),
        .failed(Failure(code: "x", message: "failed"))
    ]
    let encoded = try JSONEncoder().encode(events)
    let decoded = try JSONDecoder().decode([TaskEvent].self, from: encoded)
    #expect(decoded == events)
}

@Test func journalAppendLoadsEventsWithMonotonicSequence() async throws {
    let root = try tempDirectory()
    let store = JSONLTaskJournalStore(root: root, clock: fixedClock)
    let event = TaskEvent.start(StartInput(runID: "run-1", text: "Do it", taskRoot: root.path))
    let reduction = try TaskReducer.reduce(TaskState(), event)

    try await store.append(runID: "run-1", event: event, state: reduction.state, commands: reduction.commands)

    let events = try await store.loadEvents(runID: "run-1")
    let records = try await store.loadRecords(runID: "run-1")
    #expect(events == [event])
    #expect(records.map(\.seq) == [1])
    #expect(records.first?.causationID == reduction.commands.first?.key)
}

@Test func journalReplayMatchesDirectReducerReplay() async throws {
    let root = try tempDirectory()
    let store = JSONLTaskJournalStore(root: root, clock: fixedClock)
    let events: [TaskEvent] = [
        .start(StartInput(runID: "run-2", text: "Ship", taskRoot: root.path)),
        .planProposed(Plan(summary: "Ship safely", steps: ["inspect", "verify"])),
        .executionCompleted("Result [U1]"),
        .verificationReported(VerificationReport(passed: true, summary: "ok"))
    ]
    var state = TaskState()
    for event in events {
        let reduction = try TaskReducer.reduce(state, event)
        state = reduction.state
        try await store.append(runID: "run-2", event: event, state: state, commands: reduction.commands)
    }

    let replayed = try await store.replayState(runID: "run-2")
    #expect(replayed == state)
}

@Test func journalSnapshotCompactsTailAndReplaysFromSnapshot() async throws {
    let root = try tempDirectory()
    let store = JSONLTaskJournalStore(root: root, clock: fixedClock)
    let start = TaskEvent.start(StartInput(runID: "run-3", text: "Plan", taskRoot: root.path))
    let plan = TaskEvent.planProposed(Plan(summary: "One", steps: ["act"]))
    let startReduction = try TaskReducer.reduce(TaskState(), start)
    let planReduction = try TaskReducer.reduce(startReduction.state, plan)

    try await store.append(runID: "run-3", event: start, state: startReduction.state, commands: startReduction.commands)
    try await store.append(runID: "run-3", event: plan, state: planReduction.state, commands: planReduction.commands)
    try await store.saveSnapshot(runID: "run-3", seq: 1, state: startReduction.state, retainRecentRecords: 1)

    let retainedRecords = try await store.loadRecords(runID: "run-3")
    let replayed = try await store.replayState(runID: "run-3")
    #expect(retainedRecords.map(\.seq) == [2])
    #expect(replayed == planReduction.state)
}

@Test func journalRunIDSanitizationPreventsNestedJournalPath() async throws {
    let root = try tempDirectory()
    let store = JSONLTaskJournalStore(root: root, clock: fixedClock)
    let path = try await store.journalPath(runID: "a/b")
    #expect(URL(fileURLWithPath: path).lastPathComponent == "a_b.jsonl")
}

@Test func effectStoreReturnsCompletedRecordWithoutReservingDuplicateAttempt() async throws {
    let root = try tempDirectory()
    let store = JSONTaskEffectStore(root: root, clock: fixedClock, maxAttempts: 3)
    let command = TaskCommand.readFile(ReadFileCommand(path: "a.txt", key: "run:read:1"))

    let reserved = try await store.reserve(command: command, runID: "run-4", effectID: "effect-1")
    let completed = try await store.succeed(record: reserved, output: "snapshot")
    let second = try await store.reserve(command: command, runID: "run-4", effectID: "effect-2")

    #expect(completed.status == .succeeded)
    #expect(second.id == "effect-1")
    #expect(second.status == .succeeded)
    #expect(second.output == "snapshot")
    #expect(second.attempts == 1)
}

@Test func effectStoreRetriesFailedRecordUntilMaxAttempts() async throws {
    let root = try tempDirectory()
    let store = JSONTaskEffectStore(root: root, clock: fixedClock, maxAttempts: 2)
    let command = TaskCommand.webSearch(WebSearchCommand(query: "q", key: "run:web:1"))

    let first = try await store.reserve(command: command, runID: "run-5", effectID: "effect-1")
    let failedFirst = try await store.fail(record: first, failure: Failure(code: "network", message: "offline"))
    let second = try await store.reserve(command: command, runID: "run-5", effectID: "effect-2")
    let failedSecond = try await store.fail(record: second, failure: Failure(code: "network", message: "offline again"))
    let third = try await store.reserve(command: command, runID: "run-5", effectID: "effect-3")

    #expect(failedFirst.attempts == 1)
    #expect(second.status == .reserved)
    #expect(second.attempts == 2)
    #expect(failedSecond.status == .failed)
    #expect(third.status == .failed)
    #expect(third.attempts == 2)
}
