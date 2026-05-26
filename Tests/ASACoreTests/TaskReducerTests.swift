import XCTest
@testable import ASACore

final class TaskReducerTests: XCTestCase {
    func testStartRunPlansFirstAndNormalizesInput() throws {
        let reduction = try TaskReducer.reduce(TaskState(), .start(StartInput(
            runID: " run-1 ",
            text: " summarize repo ",
            taskRoot: " /tmp/work ",
            bindings: [" mode ": " brief ", " ": "ignored", "empty": " "],
            userEvidence: [" note ", " "]
        )))

        XCTAssertEqual(reduction.state.runID, "run-1")
        XCTAssertEqual(reduction.state.goal.text, "summarize repo")
        XCTAssertEqual(reduction.state.context.taskRoot, "/tmp/work")
        XCTAssertEqual(reduction.state.context.bindings, ["mode": "brief"])
        XCTAssertEqual(reduction.state.context.userEvidence, ["note"])
        XCTAssertEqual(reduction.state.phase, .plan)
        XCTAssertEqual(reduction.state.version, 1)
        XCTAssertEqual(reduction.state.pending, PendingCommand(kind: "task.call_model", key: "run-1:plan:1"))
        guard case .callModel(let command) = reduction.commands.first else { return XCTFail("expected call model") }
        XCTAssertEqual(command.purpose, "plan")
        XCTAssertEqual(command.input.goal, "summarize repo")
        XCTAssertEqual(command.input.bindings, ["mode": "brief"])
        XCTAssertEqual(command.input.userEvidence, ["note"])
    }

    func testPlanWithoutQuestionsMovesToAct() throws {
        let started = try TaskReducer.reduce(TaskState(), .start(StartInput(runID: "run-1", text: "write docs"))).state
        let reduction = try TaskReducer.reduce(started, .planProposed(Plan(summary: " do it ", steps: [" inspect ", " write ", " "])))

        XCTAssertEqual(reduction.state.phase, .act)
        XCTAssertEqual(reduction.state.plan, Plan(summary: "do it", steps: ["inspect", "write"]))
        XCTAssertEqual(reduction.state.pending, PendingCommand(kind: "task.call_model", key: "run-1:act:2"))
        guard case .callModel(let command) = reduction.commands.first else { return XCTFail("expected call model") }
        XCTAssertEqual(command.input.planSummary, "do it")
        XCTAssertEqual(command.input.planSteps, ["inspect", "write"])
    }

    func testEmptyPlanSummaryDefaults() throws {
        let state = TaskState(runID: "run-1", goal: Goal(text: "work"), phase: .plan, version: 1)
        let reduction = try TaskReducer.reduce(state, .planProposed(Plan(summary: " ")))
        XCTAssertEqual(reduction.state.plan?.summary, "execute the requested task")
    }

    func testPlanQuestionEntersWaitWithAskAndWaitCommands() throws {
        let state = TaskState(runID: "run-1", goal: Goal(text: "deploy"), phase: .plan, version: 1)
        let reduction = try TaskReducer.reduce(state, .planProposed(Plan(
            summary: "need target",
            questions: ["Which environment?"],
            waitBinding: "environment"
        )))

        XCTAssertEqual(reduction.state.phase, .wait)
        XCTAssertEqual(reduction.state.pending, PendingCommand(kind: "task.wait_for_signal", key: "run-1:wait:2", signal: "human_response", question: "Which environment?", binding: "environment"))
        XCTAssertEqual(reduction.commands.count, 2)
        guard case .askHuman(let ask) = reduction.commands[0], case .waitForSignal(let wait) = reduction.commands[1] else {
            return XCTFail("expected ask and wait commands")
        }
        XCTAssertEqual(ask.question, "Which environment?")
        XCTAssertEqual(ask.binding, "environment")
        XCTAssertEqual(wait.signal, "human_response")
        XCTAssertEqual(wait.binding, "environment")
    }

    func testHumanResponseStoresBindingAndReturnsToPlan() throws {
        let waiting = TaskState(
            runID: "run-1",
            goal: Goal(text: "deploy"),
            phase: .wait,
            context: TaskContext(bindings: ["mode": "safe"]),
            pending: PendingCommand(kind: "task.wait_for_signal", key: "run-1:wait:2", signal: "human_response", question: "Which environment?", binding: "environment"),
            version: 2
        )

        let reduction = try TaskReducer.reduce(waiting, .humanResponded(" prod "))

        XCTAssertEqual(reduction.state.phase, .plan)
        XCTAssertEqual(reduction.state.context.bindings, ["mode": "safe", "environment": "prod"])
        XCTAssertEqual(reduction.state.context.signals, [SignalFact(signal: "human_response", question: "Which environment?", binding: "environment", payload: "prod")])
        guard case .callModel(let command) = reduction.commands.first else { return XCTFail("expected call model") }
        XCTAssertEqual(command.purpose, "plan")
        XCTAssertEqual(command.input.bindings["environment"], "prod")
    }

    func testHumanResponseWithoutBindingStoresClarification() throws {
        let waiting = TaskState(
            runID: "run-1",
            goal: Goal(text: "deploy"),
            phase: .wait,
            pending: PendingCommand(kind: "task.wait_for_signal", key: "run-1:wait:2", signal: "human_response", question: "Add detail"),
            version: 2
        )
        let reduction = try TaskReducer.reduce(waiting, .humanResponded(" use safe default "))
        XCTAssertEqual(reduction.state.context.clarifications, ["use safe default"])
    }

    func testSignalResumeRejectsOutsideWait() {
        XCTAssertThrowsError(try TaskReducer.reduce(TaskState(phase: .act), .humanResponded("yes")))
    }

    func testSignalMismatchIsRejected() {
        let waiting = TaskState(
            runID: "run-1",
            phase: .wait,
            pending: PendingCommand(kind: "task.wait_for_signal", key: "run-1:wait:1", signal: "background_result"),
            version: 1
        )
        XCTAssertThrowsError(try TaskReducer.reduce(waiting, .humanResponded("done")))
    }

    func testBackgroundSignalResumesMatchingWait() throws {
        let waiting = TaskState(
            runID: "run-1",
            phase: .wait,
            pending: PendingCommand(kind: "task.wait_for_signal", key: "run-1:wait:1", signal: "background_result", binding: "result"),
            version: 1
        )
        let reduction = try TaskReducer.reduce(waiting, .signalReceived(signal: "background_result", payload: "complete"))
        XCTAssertEqual(reduction.state.phase, .plan)
        XCTAssertEqual(reduction.state.context.bindings["result"], "complete")
        XCTAssertEqual(reduction.state.context.signals, [SignalFact(signal: "background_result", binding: "result", payload: "complete")])
    }

    func testTimeoutFailsWaitingRun() throws {
        let waiting = TaskState(
            runID: "run-1",
            phase: .wait,
            pending: PendingCommand(kind: "task.wait_for_signal", key: "run-1:wait:2", signal: "human_response", question: "Which environment?"),
            version: 2
        )
        let reduction = try TaskReducer.reduce(waiting, .timeoutFired(key: "run-1:wait:2"))
        XCTAssertEqual(reduction.state.phase, .failed)
        XCTAssertEqual(reduction.state.failure, Failure(code: "timeout", message: "wait timed out: Which environment?"))
        XCTAssertTrue(reduction.commands.isEmpty)
    }

    func testTimeoutRejectsWrongKey() {
        let waiting = TaskState(
            runID: "run-1",
            phase: .wait,
            pending: PendingCommand(kind: "task.wait_for_signal", key: "run-1:wait:2"),
            version: 2
        )
        XCTAssertThrowsError(try TaskReducer.reduce(waiting, .timeoutFired(key: "run-1:wait:3")))
    }

    func testActionProposedMapsEveryActionToCommand() throws {
        let state = TaskState(runID: "run-1", phase: .act, version: 3)
        let cases: [(ActionProposal, String)] = [
            (ActionProposal(type: .read, path: " /tmp/a.txt "), "task.read_file"),
            (ActionProposal(type: .write, path: "/tmp/a.txt", content: "x"), "task.write_file"),
            (ActionProposal(type: .edit, path: "/tmp/a.txt", oldString: "a", newString: "b"), "task.edit_file"),
            (ActionProposal(type: .multiedit, path: "/tmp/a.txt", edits: [TextEdit(oldString: "a", newString: "b")]), "task.multi_edit_file"),
            (ActionProposal(type: .evidenceRead, path: "README.md", offset: 2, limit: 5), "task.read_evidence"),
            (ActionProposal(type: .grep, pattern: "NEEDLE", glob: "src/**/*.swift"), "task.grep_evidence"),
            (ActionProposal(type: .glob, pattern: "src/**/*.swift"), "task.glob_evidence"),
            (ActionProposal(type: .semanticSearch, query: "runtime", glob: "Sources/**/*.swift", limit: 10), "task.semantic_search"),
            (ActionProposal(type: .webFetch, url: "https://example.com", prompt: "summary"), "task.web_fetch"),
            (ActionProposal(type: .webSearch, query: "minigo", limit: 3), "task.web_search")
        ]

        for (proposal, kind) in cases {
            let reduction = try TaskReducer.reduce(state, .actionProposed(proposal))
            XCTAssertEqual(reduction.state.phase, .act)
            XCTAssertEqual(reduction.commands.first?.kind, kind)
            XCTAssertEqual(reduction.commands.first?.key.hasPrefix("run-1:"), true)
            XCTAssertEqual(reduction.state.pending?.kind, kind)
        }
    }

    func testEmptyMultiEditActionThrows() {
        let state = TaskState(runID: "run-1", phase: .act, version: 2)
        XCTAssertThrowsError(try TaskReducer.reduce(state, .actionProposed(ActionProposal(type: .multiedit, path: "/tmp/a.txt"))))
    }

    func testFileReadMergesSnapshotAndLoopsBackToAct() throws {
        let state = TaskState(runID: "run-1", goal: Goal(text: "inspect"), phase: .act, plan: Plan(summary: "inspect"), version: 2)
        let reduction = try TaskReducer.reduce(state, .fileRead(FileSnapshot(path: " /tmp/a.txt ", content: "hello", digest: "d")))

        XCTAssertEqual(reduction.state.phase, .act)
        XCTAssertEqual(reduction.state.context.files.map(\.path), ["/tmp/a.txt"])
        guard case .callModel(let command) = reduction.commands.first else { return XCTFail("expected call model") }
        XCTAssertEqual(command.purpose, "act")
        XCTAssertEqual(command.input.files.count, 1)
    }

    func testFileWrittenReplacesSnapshotAndRecordsLastOutput() throws {
        let old = FileSnapshot(path: "/tmp/a.txt", content: "old", digest: "1")
        let state = TaskState(runID: "run-1", phase: .act, context: TaskContext(files: [old]), version: 1)
        let reduction = try TaskReducer.reduce(state, .fileWritten(FileSnapshot(path: " /tmp/a.txt ", content: "new", digest: "2")))
        XCTAssertEqual(reduction.state.context.files, [FileSnapshot(path: "/tmp/a.txt", content: "new", digest: "2")])
        XCTAssertEqual(reduction.state.context.lastOutput, "wrote /tmp/a.txt")
    }

    func testFileMultiEditedLoopsBackToAct() throws {
        let state = TaskState(runID: "run-1", phase: .act, version: 1)
        let after = FileSnapshot(path: "/tmp/a.txt", content: "after", digest: "2")
        let reduction = try TaskReducer.reduce(state, .fileMultiEdited(before: FileSnapshot(path: "/tmp/a.txt", digest: "1"), after: after, applied: 2))
        XCTAssertEqual(reduction.state.context.lastOutput, "applied 2 edits to /tmp/a.txt")
        XCTAssertEqual(reduction.state.phase, .act)
        guard case .callModel = reduction.commands.first else { return XCTFail("expected call model") }
    }

    func testEvidenceCollectedLoopsBackToActAndDedupes() throws {
        let state = TaskState(
            runID: "run-1",
            goal: Goal(text: "inspect repo"),
            phase: .act,
            context: TaskContext(collectedEvidence: ["[GLOB] src/**/*.go\n- src/main.go"]),
            plan: Plan(summary: "inspect"),
            version: 3
        )
        let reduction = try TaskReducer.reduce(state, .evidenceCollected(source: "glob", items: ["[GLOB] src/**/*.go\n- src/main.go", "[GREP] NEEDLE\n- src/main.go:2: // note"]))

        XCTAssertEqual(reduction.state.phase, .act)
        XCTAssertEqual(reduction.state.context.collectedEvidence.count, 2)
        XCTAssertEqual(reduction.state.context.lastOutput, "collected 2 evidence item(s) via glob")
        guard case .callModel(let command) = reduction.commands.first else { return XCTFail("expected call model") }
        XCTAssertEqual(command.input.collectedEvidence.count, 2)
    }

    func testExecutionCompletedMovesToVerifyAndRunsDefaultChecks() throws {
        let state = TaskState(runID: "run-1", phase: .act, context: TaskContext(userEvidence: ["runtime surface: task"]), plan: Plan(summary: "inspect", steps: ["read"]), version: 4)
        let reduction = try TaskReducer.reduce(state, .executionCompleted(" result [U1] "))

        XCTAssertEqual(reduction.state.phase, .verify)
        XCTAssertEqual(reduction.state.result, TaskResult(output: "result [U1]"))
        guard case .runChecks(let command) = reduction.commands.first else { return XCTFail("expected run checks") }
        XCTAssertTrue(command.suite.map(\.name).contains("user_evidence_cited"))
    }

    func testVerificationSuccessEndsDone() throws {
        let state = TaskState(runID: "run-1", phase: .verify, version: 5)
        let reduction = try TaskReducer.reduce(state, .verificationReported(VerificationReport(passed: true)))
        XCTAssertEqual(reduction.state.phase, .done)
        XCTAssertNil(reduction.state.failure)
        XCTAssertTrue(reduction.commands.isEmpty)
    }

    func testVerificationFailureEndsFailedWithBestMessage() throws {
        let state = TaskState(runID: "run-1", phase: .verify, version: 5)
        let report = VerificationReport(passed: false, checks: [CheckResult(name: "result_non_empty", passed: false, output: "result was empty")])
        let reduction = try TaskReducer.reduce(state, .verificationReported(report))
        XCTAssertEqual(reduction.state.phase, .failed)
        XCTAssertEqual(reduction.state.failure, Failure(code: "verification_failed", message: "result was empty"))
    }

    func testFailedEventEndsFailed() throws {
        let reduction = try TaskReducer.reduce(TaskState(runID: "run-1", phase: .act), .failed(Failure(code: "x", message: "boom")))
        XCTAssertEqual(reduction.state.phase, .failed)
        XCTAssertEqual(reduction.state.failure, Failure(code: "x", message: "boom"))
    }

    func testReplayAppliesEventsInOrder() throws {
        let state = try TaskReducer.replay([
            .start(StartInput(runID: "run-1", text: "work")),
            .planProposed(Plan(summary: "do it", steps: ["act"])),
            .executionCompleted("done")
        ])
        XCTAssertEqual(state.phase, .verify)
        XCTAssertEqual(state.version, 3)
        XCTAssertEqual(state.result, TaskResult(output: "done"))
    }

    func testDefaultChecksIncludeEvidenceAndUserEvidenceChecks() {
        let state = TaskState(context: TaskContext(userEvidence: ["runtime surface: task"], collectedEvidence: ["runtime surface: compat"]))
        let names = Set(TaskReducer.defaultChecks(for: state).map(\.name))
        for name in ["evidence_citations_valid", "result_claim_coverage", "relevant_evidence_conflicts_resolved", "user_evidence_present", "user_evidence_cited"] {
            XCTAssertTrue(names.contains(name), "missing \(name)")
        }
    }

    func testEnsureStateStartInputMigratesLegacyState() {
        let legacy = TaskState(
            runID: " run-1 ",
            goal: Goal(text: " summarize repo "),
            context: TaskContext(taskRoot: " /tmp/work ", bindings: [" mode ": " brief "], userEvidence: [" evidence://1 "]),
            version: 2
        )
        let migrated = TaskReducer.ensureStateStartInput(legacy)
        XCTAssertEqual(migrated.start, StartInput(runID: "run-1", text: "summarize repo", taskRoot: "/tmp/work", bindings: ["mode": "brief"], userEvidence: ["evidence://1"]))
    }

    func testEnsureStateStartInputLeavesNewStateUnchanged() {
        let state = TaskState(start: StartInput(runID: "existing", text: "task"), version: 2)
        XCTAssertEqual(TaskReducer.ensureStateStartInput(state), state)
    }
}
