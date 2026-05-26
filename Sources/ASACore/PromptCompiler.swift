import Foundation

public struct PromptCompiler: Sendable {
    public var baseSystemPrompt: String

    public init(baseSystemPrompt: String = PromptCompiler.defaultBaseSystemPrompt) {
        self.baseSystemPrompt = baseSystemPrompt.trimmed
    }

    public func compile(_ input: PromptInput, recentEvents: [TaskEvent] = []) -> String {
        var blocks: [String] = []
        blocks.append(baseSystemPrompt)
        blocks.append(section("GOAL", [input.goal]))
        blocks.append(section("PLAN", [input.planSummary]))
        blocks.append(section("STEPS", numbered(input.planSteps)))
        blocks.append(section("BINDINGS", keyValueLines(input.bindings)))
        blocks.append(section("CLARIFICATIONS", numbered(input.clarifications)))
        blocks.append(section("USER EVIDENCE", evidenceLines(prefix: "U", values: input.userEvidence)))
        blocks.append(section("COLLECTED EVIDENCE", evidenceLines(prefix: "C", values: input.collectedEvidence)))
        blocks.append(section("SKILLS", skillLines(input.skillBlocks)))
        blocks.append(section("FINAL ANSWER CONTRACT", finalAnswerContractLines()))
        blocks.append(section("WORKSPACE", workspaceLines(root: input.taskRoot)))
        blocks.append(section("SIGNALS", signalLines(input.signals)))
        blocks.append(section("FILES", fileLines(input.files)))
        blocks.append(section("ACTION CONTRACT", actionContractLines()))
        blocks.append(section("LAST OUTPUT", [input.lastOutput]))
        blocks.append(section("RECENT JOURNAL", recentEventLines(recentEvents)))
        blocks.append("Return either one JSON action object or a direct, verifiable final answer.")
        return blocks.map { $0.trimmed }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    public static let defaultBaseSystemPrompt = "You are ASA. Execute only the requested task, use evidence precisely, and choose the smallest correct next step."

    private func section(_ title: String, _ lines: [String]) -> String {
        let body = lines.map { $0.trimmed }.filter { !$0.isEmpty }
        if body.isEmpty { return "[\(title)]\n(none)" }
        return "[\(title)]\n" + body.joined(separator: "\n")
    }

    private func numbered(_ values: [String]) -> [String] {
        values.enumerated().map { index, value in "\(index + 1). \(value)" }
    }

    private func keyValueLines(_ values: [String: String]) -> [String] {
        values.keys.sorted().compactMap { key in
            guard let value = values[key]?.trimmed, !key.trimmed.isEmpty, !value.isEmpty else { return nil }
            return "\(key.trimmed)=\(value)"
        }
    }

    private func evidenceLines(prefix: String, values: [String]) -> [String] {
        values.enumerated().map { index, value in "[\(prefix)\(index + 1)] \(value)" }
    }

    private func skillLines(_ values: [String]) -> [String] {
        values.map { $0.trimmed }.filter { !$0.isEmpty }
    }

    private func signalLines(_ signals: [SignalFact]) -> [String] {
        signals.enumerated().map { index, signal in
            let payload = signal.payload.trimmed.isEmpty ? "(empty)" : signal.payload.trimmed
            return "\(index + 1). \(signal.signal.trimmed): \(payload)"
        }
    }

    private func fileLines(_ files: [FileSnapshot]) -> [String] {
        files.map { file in
            var line = "path=\(file.path) digest=\(file.digest) bytes=\(file.byteSize) lines=\(file.lineCount)"
            if !file.content.trimmed.isEmpty {
                line += "\n" + file.content
            }
            return line
        }
    }

    private func recentEventLines(_ events: [TaskEvent]) -> [String] {
        events.enumerated().map { index, event in "\(index + 1). \(eventSummary(event))" }
    }

    private func workspaceLines(root: String) -> [String] {
        let rootLine = root.trimmed.isEmpty ? "use task-scoped paths only" : root
        return [rootLine, "do not use ../ to escape the task root"]
    }

    private func finalAnswerContractLines() -> [String] {
        [
            "answer only after enough evidence exists or state the evidence gap",
            "cite evidence labels when making factual claims from evidence",
            "do not fabricate files, test results, or verification status"
        ]
    }

    private func actionContractLines() -> [String] {
        [
            "Return exactly one JSON object for tool use.",
            #"read: {"type":"read","path":"relative/path"}"#,
            #"write: {"type":"write","path":"relative/path","content":"..."}"#,
            #"edit: {"type":"edit","path":"relative/path","old_string":"...","new_string":"..."}"#,
            #"multiedit: {"type":"multiedit","path":"relative/path","edits":[{"old_string":"...","new_string":"..."}]}"#,
            #"evidence_read: {"type":"evidence_read","path":"relative/path","offset":0,"limit":100}"#,
            #"grep: {"type":"grep","pattern":"regex","glob":"*.swift"}"#,
            #"glob: {"type":"glob","pattern":"**/*.swift"}"#,
            #"semantic_search: {"type":"semantic_search","query":"...","glob":"*.swift","limit":5}"#,
            #"web_fetch: {"type":"web_fetch","url":"https://...","prompt":"optional"}"#,
            #"web_search: {"type":"web_search","query":"...","limit":5}"#,
            "If no action is needed, return final answer text instead of JSON."
        ]
    }

    private func eventSummary(_ event: TaskEvent) -> String {
        switch event {
        case .start(let input): return "start \(input.runID)"
        case .planProposed(let plan): return "plan \(plan.summary)"
        case .actionProposed(let action): return "action \(action.type.rawValue)"
        case .fileRead(let file): return "file read \(file.path)"
        case .fileWritten(let file): return "file written \(file.path)"
        case .fileEdited(_, let after): return "file edited \(after.path)"
        case .fileMultiEdited(_, let after, let applied): return "file multiedited \(after.path) x\(applied)"
        case .evidenceCollected(let source, let items): return "evidence \(source) x\(items.count)"
        case .humanResponded: return "human responded"
        case .signalReceived(let signal, _): return "signal \(signal)"
        case .timeoutFired(let key): return "timeout \(key)"
        case .executionCompleted: return "execution completed"
        case .verificationReported(let report): return "verification \(report.passed ? "passed" : "failed")"
        case .failed(let failure): return "failed \(failure.code)"
        }
    }
}
