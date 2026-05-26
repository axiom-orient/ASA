import Foundation
import ASACore

public protocol PlanningPolicy: Sendable {
    func plan(_ input: PromptInput) throws -> Plan
}

public struct DefaultPlanningPolicy: PlanningPolicy {
    public init() {}

    public func plan(_ input: PromptInput) throws -> Plan {
        let goal = input.goal.trimmedForApplication
        let waitDirectives = try WaitDirective.parseAll(in: goal)
        if waitDirectives.count > 1 {
            throw Failure(code: "invalid_plan_input", message: "only one @wait directive is supported")
        }

        let cleanedGoal = WaitDirective.removeAll(from: goal).trimmedForApplication
        let summary = cleanedGoal.isEmpty ? "execute the requested task" : cleanedGoal
        var steps = [
            "understand the request",
            "produce the smallest correct answer",
            "verify the output is concrete and non-empty"
        ]
        if !input.userEvidence.isEmpty {
            steps.append("use supplied evidence first")
        }
        if !input.collectedEvidence.isEmpty {
            steps.append("use collected evidence only after supplied evidence")
        }
        if !input.bindings.isEmpty || !input.clarifications.isEmpty || !input.signals.isEmpty {
            steps.append("apply provided inputs before asking for more")
        }

        if let unresolved = firstUnresolvedPlaceholder(in: summary, bindings: input.bindings) {
            return Plan(
                summary: summary,
                steps: steps,
                questions: ["Provide value for \(unresolved)"],
                waitSignal: TaskReducer.humanResponseSignal,
                waitBinding: unresolved
            )
        }

        if let wait = waitDirectives.first, !waitWasSatisfied(wait, by: input.signals) {
            return Plan(
                summary: summary,
                steps: steps,
                questions: [wait.question],
                waitSignal: wait.signal,
                waitBinding: wait.binding,
                waitTimeout: wait.timeout
            )
        }

        return Plan(summary: summary, steps: steps)
    }

    private func firstUnresolvedPlaceholder(in text: String, bindings: [String: String]) -> String? {
        let regex = try? NSRegularExpression(pattern: #"\{\{\s*([^{}]+?)\s*\}\}"#)
        guard let regex else { return nil }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        for match in regex.matches(in: text, range: nsRange) {
            guard match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { continue }
            let key = String(text[range]).trimmedForApplication
            if key.isEmpty { continue }
            if bindings[key]?.trimmedForApplication.isEmpty == false { continue }
            return key
        }
        return nil
    }

    private func waitWasSatisfied(_ wait: WaitDirective, by signals: [SignalFact]) -> Bool {
        signals.contains { signal in
            signal.signal.trimmedForApplication == wait.signal && !signal.payload.trimmedForApplication.isEmpty
        }
    }
}

package struct WaitDirective: Sendable, Equatable {
    package var signal: String
    package var timeout: String
    package var question: String
    package var binding: String

    private static let pattern = #"@wait(?:\s+(human|background|human_response|background_result))?(?:\s+([0-9]+(?:ms|s|m|h)))?\s*:\s*([^\n]+)"#

    package static func parseAll(in text: String) throws -> [WaitDirective] {
        let regex = try NSRegularExpression(pattern: pattern)
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        return try regex.matches(in: text, range: nsRange).map { match in
            let rawSignal = capture(match, at: 1, in: text)
            let timeout = capture(match, at: 2, in: text)
            let question = capture(match, at: 3, in: text)
            let signal = normalizeSignal(rawSignal)
            if question.isEmpty {
                throw Failure(code: "invalid_plan_input", message: "@wait question is required")
            }
            return WaitDirective(signal: signal, timeout: timeout, question: question, binding: "")
        }
    }

    package static func removeAll(from text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, range: nsRange, withTemplate: "").trimmedForApplication
    }

    private static func capture(_ match: NSTextCheckingResult, at index: Int, in text: String) -> String {
        guard index < match.numberOfRanges, match.range(at: index).location != NSNotFound, let range = Range(match.range(at: index), in: text) else {
            return ""
        }
        return String(text[range]).trimmedForApplication
    }

    private static func normalizeSignal(_ raw: String) -> String {
        switch raw.trimmedForApplication {
        case "", "human", "human_response": return TaskReducer.humanResponseSignal
        case "background", "background_result": return TaskReducer.backgroundResultSignal
        default: return TaskReducer.humanResponseSignal
        }
    }
}

package extension String {
    var trimmedForApplication: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
