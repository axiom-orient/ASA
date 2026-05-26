import Foundation
import Testing
import ASACore
import ASARuntime
import ASAApplication

@Suite("Application planning")
struct ApplicationPlanningTests {
    @Test func unresolvedPlaceholderProducesHumanWaitPlan() throws {
        let policy = DefaultPlanningPolicy()
        let plan = try policy.plan(PromptInput(goal: "summarize {{file}}", bindings: [:]))
        #expect(plan.summary == "summarize {{file}}")
        #expect(plan.questions == ["Provide value for file"])
        #expect(plan.waitSignal == TaskReducer.humanResponseSignal)
        #expect(plan.waitBinding == "file")
    }

    @Test func waitDirectiveProducesBackgroundWaitPlanAndStripsDirectiveFromSummary() throws {
        let policy = DefaultPlanningPolicy()
        let plan = try policy.plan(PromptInput(goal: "collect result @wait background 5s: batch finished"))
        #expect(plan.summary == "collect result")
        #expect(plan.questions == ["batch finished"])
        #expect(plan.waitSignal == TaskReducer.backgroundResultSignal)
        #expect(plan.waitTimeout == "5s")
    }
}

@Suite("Prompt compiler")
struct PromptCompilerTests {
    @Test func promptCompilerRendersStableCoreSections() {
        let input = PromptInput(
            goal: "write answer",
            taskRoot: "/tmp/task",
            planSummary: "answer directly",
            planSteps: ["read evidence", "answer"],
            bindings: ["b": "2", "a": "1"],
            userEvidence: ["Fact: one"],
            collectedEvidence: ["Fact: two"],
            skillBlocks: ["--- skill: summarize ---\nUse concise summaries."],
            files: [FileSnapshot(path: "a.swift", content: "let a = 1", digest: "d1")],
            lastOutput: "last"
        )
        let prompt = PromptCompiler().compile(input, recentEvents: [.executionCompleted("done")])
        #expect(prompt.contains("[GOAL]\nwrite answer"))
        #expect(prompt.contains("[PLAN]\nanswer directly"))
        #expect(prompt.contains("[BINDINGS]\na=1\nb=2"))
        #expect(prompt.contains("[USER EVIDENCE]\n[U1] Fact: one"))
        #expect(prompt.contains("[COLLECTED EVIDENCE]\n[C1] Fact: two"))
        #expect(prompt.contains("[SKILLS]\n--- skill: summarize ---\nUse concise summaries."))
        #expect(prompt.contains("[WORKSPACE]\n/tmp/task"))
        #expect(prompt.contains("[ACTION CONTRACT]"))
        #expect(prompt.contains("Return either one JSON action object or a direct, verifiable final answer."))
    }
}

@Suite("Command interpreter")
struct CommandInterpreterTests {
    @Test func planCommandUsesDeterministicPlanningPolicyWithoutModelPort() async throws {
        let interpreter = TaskCommandInterpreter()
        let command = TaskCommand.callModel(ModelCommand(
            purpose: "plan",
            input: PromptInput(goal: "answer"),
            key: "run:plan:1"
        ))
        let events = try await interpreter.interpret(command, state: TaskState(runID: "run"))
        guard case .planProposed(let plan) = events.first else {
            Issue.record("expected plan event")
            return
        }
        #expect(plan.summary == "answer")
        #expect(plan.steps.contains("produce the smallest correct answer"))
    }

    @Test func actCommandMapsModelActionToActionEvent() async throws {
        let interpreter = TaskCommandInterpreter(ports: TaskCommandPorts(model: FixedModelPort(output: .action(ActionProposal(type: .read, path: "README.md")))))
        let command = TaskCommand.callModel(ModelCommand(
            purpose: "act",
            input: PromptInput(goal: "read"),
            key: "run:act:1"
        ))
        let events = try await interpreter.interpret(command, state: TaskState(runID: "run"))
        #expect(events == [.actionProposed(ActionProposal(type: .read, path: "README.md"))])
    }

    @Test func editCommandRequiresPriorSnapshot() async throws {
        let interpreter = TaskCommandInterpreter(ports: TaskCommandPorts(file: FixedFilePort()))
        let command = TaskCommand.editFile(EditFileCommand(path: "a.txt", oldString: "old", newString: "new", key: "run:edit:1"))
        do {
            _ = try await interpreter.interpret(command, state: TaskState(runID: "run"))
            Issue.record("expected file_snapshot_required failure")
        } catch let failure as Failure {
            #expect(failure.code == "file_snapshot_required")
        }
    }
}

@Suite("Core service")
struct CoreServiceTests {
    @Test func runCompletesCorePathAndCanLoadJournaledState() async throws {
        let root = temporaryDirectory("asa-app-service")
        let clock = FixedTaskClock(TaskInstant(millisecondsSinceUnixEpoch: 1_700_000_000_000))
        let service = CoreService(config: CoreServiceConfig(
            journal: JSONLTaskJournalStore(root: root.appendingPathComponent("journal"), clock: clock),
            effects: JSONTaskEffectStore(root: root.appendingPathComponent("effects"), clock: clock),
            identifiers: SequentialTaskIdentifier(runPrefix: "run", effectPrefix: "effect"),
            interpreter: TaskCommandInterpreter(ports: TaskCommandPorts(model: FixedModelPort(output: .finalText("completed answer"))))
        ))
        let result = try await service.run(CoreRequest(runID: "run-1", text: "answer", taskRoot: "/tmp/task"))
        #expect(result.state.phase == TaskPhase.done)
        #expect(result.rendered == "completed answer")
        #expect(result.state.verification?.passed == true)
        #expect(FileManager.default.fileExists(atPath: result.journalPath))

        let loaded = try await service.load(runID: "run-1")
        #expect(loaded.state == result.state)
        #expect(loaded.rendered == result.rendered)
    }

    @Test func runRejectsSameRunIDWithDifferentStartInput() async throws {
        let root = temporaryDirectory("asa-app-run-id-conflict")
        let clock = FixedTaskClock(TaskInstant(millisecondsSinceUnixEpoch: 1_700_000_000_010))
        let service = CoreService(config: CoreServiceConfig(
            journal: JSONLTaskJournalStore(root: root.appendingPathComponent("journal"), clock: clock),
            effects: JSONTaskEffectStore(root: root.appendingPathComponent("effects"), clock: clock),
            identifiers: SequentialTaskIdentifier(runPrefix: "run", effectPrefix: "effect"),
            interpreter: TaskCommandInterpreter(ports: TaskCommandPorts(model: FixedModelPort(output: .finalText("completed answer"))))
        ))

        let first = try await service.run(CoreRequest(runID: "run-conflict", text: "answer", taskRoot: "/tmp/task"))
        let same = try await service.run(CoreRequest(runID: " run-conflict ", text: " answer ", taskRoot: " /tmp/task "))
        #expect(same.state == first.state)

        do {
            _ = try await service.run(CoreRequest(runID: "run-conflict", text: "different answer", taskRoot: "/tmp/task"))
            Issue.record("expected run_id_conflict")
        } catch let failure as Failure {
            #expect(failure.code == "run_id_conflict")
        }
    }

    @Test func signalResumesWaitingRunAndPersistsBinding() async throws {
        let root = temporaryDirectory("asa-app-signal")
        let clock = FixedTaskClock(TaskInstant(millisecondsSinceUnixEpoch: 1_700_000_000_001))
        let service = CoreService(config: CoreServiceConfig(
            journal: JSONLTaskJournalStore(root: root.appendingPathComponent("journal"), clock: clock),
            effects: JSONTaskEffectStore(root: root.appendingPathComponent("effects"), clock: clock),
            identifiers: SequentialTaskIdentifier(runPrefix: "run", effectPrefix: "effect"),
            interpreter: TaskCommandInterpreter(ports: TaskCommandPorts(model: FixedModelPort(output: .finalText("completed after signal"))))
        ))
        let waiting = try await service.run(CoreRequest(runID: "run-signal", text: "summarize {{file}}", taskRoot: "/tmp/task"))
        #expect(waiting.state.phase == TaskPhase.wait)
        #expect(waiting.state.pending?.binding == "file")

        let resumed = try await service.signal(CoreSignalRequest(runID: "run-signal", response: "README.md"))
        #expect(resumed.state.phase == TaskPhase.done)
        #expect(resumed.state.context.bindings["file"] == "README.md")
        #expect(resumed.rendered == "completed after signal")

        let loaded = try await service.load(runID: "run-signal")
        #expect(loaded.state == resumed.state)
    }

    @Test func timeoutRejectsWrongKeyWithoutAdvancingAndAcceptsMatchingKey() async throws {
        let root = temporaryDirectory("asa-app-timeout")
        let clock = FixedTaskClock(TaskInstant(millisecondsSinceUnixEpoch: 1_700_000_000_002))
        let service = CoreService(config: CoreServiceConfig(
            journal: JSONLTaskJournalStore(root: root.appendingPathComponent("journal"), clock: clock),
            effects: JSONTaskEffectStore(root: root.appendingPathComponent("effects"), clock: clock),
            identifiers: SequentialTaskIdentifier(runPrefix: "run", effectPrefix: "effect"),
            interpreter: TaskCommandInterpreter(ports: TaskCommandPorts(model: FixedModelPort(output: .finalText("unused"))))
        ))
        let waiting = try await service.run(CoreRequest(runID: "run-timeout", text: "summarize {{file}}", taskRoot: "/tmp/task"))
        let originalVersion = waiting.state.version
        #expect(waiting.state.phase == TaskPhase.wait)

        do {
            _ = try await service.timeout(CoreTimeoutRequest(runID: "run-timeout", key: "wrong"))
            Issue.record("expected timeout_key_mismatch")
        } catch let failure as Failure {
            #expect(failure.code == "timeout_key_mismatch")
        }
        let unchanged = try await service.load(runID: "run-timeout")
        #expect(unchanged.state.version == originalVersion)
        #expect(unchanged.state.phase == TaskPhase.wait)

        let key = try #require(waiting.state.pending?.key)
        let failed = try await service.timeout(CoreTimeoutRequest(runID: "run-timeout", key: key))
        #expect(failed.state.phase == TaskPhase.failed)
        #expect(failed.state.failure?.code == "timeout")
    }

    @Test func toolHookCanBlockBeforeToolUseWithoutRunningFilePort() async throws {
        let root = temporaryDirectory("asa-app-hook")
        let clock = FixedTaskClock(TaskInstant(millisecondsSinceUnixEpoch: 1_700_000_000_003))
        let hook = BlockingHookPort(blockBeforeTool: "Read", message: "read blocked")
        let service = CoreService(config: CoreServiceConfig(
            journal: JSONLTaskJournalStore(root: root.appendingPathComponent("journal"), clock: clock),
            effects: JSONTaskEffectStore(root: root.appendingPathComponent("effects"), clock: clock),
            identifiers: SequentialTaskIdentifier(runPrefix: "run", effectPrefix: "effect"),
            interpreter: TaskCommandInterpreter(ports: TaskCommandPorts(
                model: FixedModelPort(output: .action(ActionProposal(type: .read, path: "a.txt"))),
                file: FixedFilePort()
            )),
            toolHooks: hook
        ))
        let result = try await service.run(CoreRequest(runID: "run-hook", text: "read a file", taskRoot: "/tmp/task"))
        #expect(result.state.phase == TaskPhase.failed)
        #expect(result.state.failure?.code == "tool_hook_blocked")
        #expect(result.state.failure?.message == "read blocked")
        #expect(await hook.beforeEvents().map(\.toolName) == ["Read"])
    }
}

private struct FixedModelPort: TaskModelPort {
    var output: ParsedModelOutput

    func complete(_ command: ModelCommand) async throws -> ParsedModelOutput {
        output
    }
}

private struct FixedFilePort: TaskFilePort {
    func read(_ command: ReadFileCommand) async throws -> FileSnapshot {
        FileSnapshot(path: command.path, content: "content", digest: "digest")
    }

    func write(_ command: WriteFileCommand) async throws -> FileSnapshot {
        FileSnapshot(path: command.path, content: command.content, digest: "digest")
    }

    func edit(_ command: EditFileCommand) async throws -> FileSnapshot {
        FileSnapshot(path: command.path, content: command.newString, digest: "digest2")
    }

    func multiEdit(_ command: MultiEditFileCommand) async throws -> FileSnapshot {
        FileSnapshot(path: command.path, content: "edited", digest: "digest3")
    }
}

private actor BlockingHookPort: ToolHookPort {
    private let blockBeforeTool: String
    private let message: String
    private var recordedBeforeEvents: [ToolHookEvent] = []

    init(blockBeforeTool: String, message: String) {
        self.blockBeforeTool = blockBeforeTool
        self.message = message
    }

    func beforeToolUse(_ event: ToolHookEvent) async throws -> ToolHookResult {
        recordedBeforeEvents.append(event)
        if event.toolName == blockBeforeTool {
            return ToolHookResult(block: true, message: message)
        }
        return ToolHookResult()
    }

    func afterToolUse(_ event: ToolHookEvent) async throws -> ToolHookResult {
        ToolHookResult()
    }

    func afterToolUseFailure(_ event: ToolHookEvent) async throws -> ToolHookResult {
        ToolHookResult()
    }

    func beforeEvents() -> [ToolHookEvent] {
        recordedBeforeEvents
    }
}

private func temporaryDirectory(_ name: String) -> URL {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(name)
        .appendingPathComponent(UUID().uuidString)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}

@Suite("Core result renderer")
struct CoreResultRendererTests {
    @Test func jsonRendererDoesNotFabricateVerificationSuccessOnFailure() throws {
        let state = TaskState(
            runID: "run",
            phase: .failed,
            failure: Failure(code: "boom", message: "failed")
        )
        let result = CoreResult(runID: "run", state: state, rendered: "failed", journalPath: "/tmp/journal")
        let json = try CoreResultRenderer().render(result, mode: .json)
        #expect(json.contains(#""phase":"failed""#))
        #expect(json.contains(#""error":{"code":"boom","message":"failed"}"#))
        #expect(!json.contains(#""verification_passed":true"#))
    }
}
