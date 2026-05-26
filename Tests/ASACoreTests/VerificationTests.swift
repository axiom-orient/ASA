import XCTest
@testable import ASACore

final class VerificationTests: XCTestCase {
    func testRunChecksPassesExpandedSuite() {
        let state = TaskState(
            goal: Goal(text: "summarize the runtime"),
            context: TaskContext(
                userEvidence: ["runtime surface: task"],
                collectedEvidence: ["runtime implementation: task runtime"],
                lastOutput: "runtime surface: task [U1]\nruntime implementation: task runtime [C1]"
            ),
            plan: Plan(summary: "summarize", steps: ["inspect", "write answer"])
        )
        let suite = ["plan_present", "plan_steps_present", "result_non_empty", "result_no_placeholders", "evidence_citations_valid", "result_claim_coverage", "relevant_evidence_conflicts_resolved", "user_evidence_present", "user_evidence_cited"].map(Check.init(name:))
        let report = Verification.runChecks(state: state, suite: suite)
        XCTAssertTrue(report.passed, "\(report)")
        XCTAssertEqual(report.checks.count, 9)
    }

    func testRunChecksFailsWhenPlanMissing() {
        let report = Verification.runChecks(state: TaskState(), suite: [Check(name: "plan_present")])
        XCTAssertFalse(report.passed)
        XCTAssertEqual(report.checks.first?.output, "plan missing")
    }

    func testRunChecksFailsWhenPlanStepsMissing() {
        let report = Verification.runChecks(state: TaskState(plan: Plan(summary: "ok")), suite: [Check(name: "plan_steps_present")])
        XCTAssertFalse(report.passed)
        XCTAssertEqual(report.checks.first?.output, "plan steps missing")
    }

    func testRunChecksFailsWhenResultIsEmpty() {
        let report = Verification.runChecks(state: TaskState(context: TaskContext(lastOutput: " ")), suite: [Check(name: "result_non_empty")])
        XCTAssertFalse(report.passed)
        XCTAssertEqual(report.checks.first?.output, "result was empty")
    }

    func testRunChecksFailsOnPlaceholders() {
        let state = TaskState(context: TaskContext(lastOutput: "deploy {{environment}}"), plan: Plan(summary: "deploy", steps: ["deploy"]))
        let report = Verification.runChecks(state: state, suite: [Check(name: "result_no_placeholders")])
        XCTAssertFalse(report.passed)
        XCTAssertEqual(report.checks.first?.output, "result contains unresolved placeholders")
    }

    func testRunChecksFailsWhenEvidenceCitationsMissing() {
        let state = TaskState(context: TaskContext(userEvidence: ["README.md"], lastOutput: "done"))
        let report = Verification.runChecks(state: state, suite: [Check(name: "evidence_citations_valid")])
        XCTAssertFalse(report.passed)
        XCTAssertEqual(report.checks.first?.output, "result missing evidence citations")
    }

    func testRunChecksFailsWhenCitationUnknown() {
        let state = TaskState(context: TaskContext(userEvidence: ["README.md"], lastOutput: "done [U9]"))
        let report = Verification.runChecks(state: state, suite: [Check(name: "evidence_citations_valid")])
        XCTAssertFalse(report.passed)
        XCTAssertTrue(report.checks.first?.output.contains("[U9]") == true)
    }

    func testRunChecksFailsWhenClaimUnitUncited() {
        let state = TaskState(context: TaskContext(userEvidence: ["runtime surface: task"], lastOutput: "runtime surface: task\nmode: json [U1]"))
        let report = Verification.runChecks(state: state, suite: [Check(name: "result_claim_coverage")])
        XCTAssertFalse(report.passed)
        XCTAssertTrue(report.checks.first?.output.contains("runtime surface: task") == true)
    }

    func testRunChecksFailsWhenUserEvidenceNotCited() {
        let state = TaskState(context: TaskContext(userEvidence: ["runtime surface: task"], collectedEvidence: ["runtime mode: json"], lastOutput: "runtime mode: json [C1]"))
        let report = Verification.runChecks(state: state, suite: [Check(name: "user_evidence_cited")])
        XCTAssertFalse(report.passed)
        XCTAssertEqual(report.checks.first?.output, "result did not cite supplied evidence")
    }

    func testRunChecksFailsWhenRelevantEvidenceConflictNotAcknowledged() {
        let state = TaskState(
            goal: Goal(text: "state the runtime surface"),
            context: TaskContext(userEvidence: ["runtime surface: task"], collectedEvidence: ["runtime surface: compat"], lastOutput: "runtime surface is task [U1]")
        )
        let report = Verification.runChecks(state: state, suite: [Check(name: "relevant_evidence_conflicts_resolved")])
        XCTAssertFalse(report.passed)
        XCTAssertTrue(report.checks.first?.output.contains("[U1]") == true)
        XCTAssertTrue(report.checks.first?.output.contains("[C1]") == true)
    }

    func testRunChecksFailsWhenConflictCitationMissing() {
        let state = TaskState(
            context: TaskContext(userEvidence: ["runtime surface: task"], collectedEvidence: ["runtime surface: compat"], lastOutput: "conflicting evidence prevents certainty [U1]")
        )
        let report = Verification.runChecks(state: state, suite: [Check(name: "relevant_evidence_conflicts_resolved")])
        XCTAssertFalse(report.passed)
        XCTAssertTrue(report.checks.first?.output.contains("[C1]") == true)
    }

    func testRunChecksPassesWhenConflictAcknowledgedWithAllLabels() {
        let state = TaskState(
            goal: Goal(text: "state the runtime surface"),
            context: TaskContext(userEvidence: ["runtime surface: task"], collectedEvidence: ["runtime surface: compat"], lastOutput: "cannot determine due to conflicting evidence [U1] [C1]")
        )
        let report = Verification.runChecks(state: state, suite: [Check(name: "relevant_evidence_conflicts_resolved"), Check(name: "result_claim_coverage"), Check(name: "user_evidence_cited")])
        XCTAssertTrue(report.passed, "\(report)")
    }

    func testRunChecksFailsClosedOnUnsupportedCheck() {
        let report = Verification.runChecks(state: TaskState(), suite: [Check(name: "mystery")])
        XCTAssertFalse(report.passed)
        XCTAssertEqual(report.checks.first?.output, #"unsupported check "mystery""#)
    }

    func testClaimUnitsExpandNestedBulletSubfieldsAndCoordination() {
        let units = ValidationTextParser.default.claimUnits("- runtime:\n  - surface: task and bgexec [U1]\n  - mode: json or text [C1]")
        let actual = Dictionary(uniqueKeysWithValues: units.map { ($0.text, $0.citations) })
        XCTAssertEqual(actual["runtime / surface: task"], ["[U1]"])
        XCTAssertEqual(actual["runtime / surface: bgexec"], ["[U1]"])
        XCTAssertEqual(actual["runtime / mode: json"], ["[C1]"])
        XCTAssertEqual(actual["runtime / mode: text"], ["[C1]"])
    }

    func testClaimUnitsSplitPlainSentencesAndSemicolonFields() {
        let units = ValidationTextParser.default.claimUnits("runtime surface is task. runtime mode is json [U1]\napi: task; cli: minigo [C1]")
        XCTAssertEqual(units, [
            ClaimUnit(text: "runtime surface is task", citations: ["[U1]"]),
            ClaimUnit(text: "runtime mode is json", citations: ["[U1]"]),
            ClaimUnit(text: "api: task", citations: ["[C1]"]),
            ClaimUnit(text: "cli: minigo", citations: ["[C1]"])
        ])
    }

    func testParserHelpersStripCitationsAndDetectConflict() {
        let parser = ValidationTextParser.default
        XCTAssertEqual(parser.citations("alpha [U1] beta [C2] alpha [U1]"), ["[U1]", "[C2]"])
        XCTAssertEqual(parser.stripCitations("alpha [U1] beta [C2]"), "alpha  beta")
        XCTAssertTrue(parser.acknowledgesConflict("The sources conflict [U1][C2]"))
        XCTAssertFalse(parser.acknowledgesConflict("The sources agree [U1][C2]"))
    }
}
