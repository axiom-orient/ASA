import Foundation

public enum Verification {
    public static func defaultChecks(for state: TaskState) -> [Check] {
        TaskReducer.defaultChecks(for: state)
    }

    public static func runChecks(state: TaskState, suite: [Check]) -> VerificationReport {
        let parsed = ValidationTextParser.default.analyze(state.context.lastOutput)
        var results: [CheckResult] = []
        var passed = true
        for check in suite {
            let result = runCheck(state: state, name: check.name.trimmed, parsed: parsed)
            results.append(result)
            passed = passed && result.passed
        }
        return VerificationReport(passed: passed, summary: passed ? "verification passed" : "verification failed", checks: results)
    }

    package static func runCheck(state: TaskState, name: String, parsed: ParsedValidationText) -> CheckResult {
        switch name {
        case "plan_present":
            let ok = state.plan != nil && !(state.plan?.summary.trimmed ?? "").isEmpty
            return CheckResult(name: name, passed: ok, output: ok ? "plan present" : "plan missing")
        case "plan_steps_present":
            let ok = state.plan != nil && !compactText(state.plan?.steps ?? []).isEmpty
            return CheckResult(name: name, passed: ok, output: ok ? "plan steps present" : "plan steps missing")
        case "result_non_empty":
            let ok = !state.context.lastOutput.trimmed.isEmpty
            return CheckResult(name: name, passed: ok, output: ok ? "result present" : "result was empty")
        case "result_no_placeholders":
            let output = state.context.lastOutput.trimmed
            let ok = !output.isEmpty && !RegexHelper.contains(pattern: #"\{\{\s*([^{}]+?)\s*\}\}"#, in: output)
            return CheckResult(name: name, passed: ok, output: ok ? "result has no unresolved placeholders" : "result contains unresolved placeholders")
        case "user_evidence_present":
            let ok = !compactText(state.context.userEvidence).isEmpty
            return CheckResult(name: name, passed: ok, output: ok ? "user evidence preserved" : "user evidence missing")
        case "evidence_citations_valid":
            return checkEvidenceCitations(state: state, name: name, parsed: parsed)
        case "result_claim_coverage":
            return checkClaimCoverage(state: state, name: name, parsed: parsed)
        case "user_evidence_cited":
            return checkUserEvidenceCited(state: state, name: name, parsed: parsed)
        case "relevant_evidence_conflicts_resolved":
            return checkRelevantEvidenceConflicts(state: state, name: name, parsed: parsed)
        default:
            return CheckResult(name: name, passed: false, output: "unsupported check \"\(name)\"")
        }
    }

    package static func checkEvidenceCitations(state: TaskState, name: String, parsed: ParsedValidationText) -> CheckResult {
        let registry = evidenceRegistry(state)
        if registry.isEmpty {
            return CheckResult(name: name, passed: true, output: "no rendered evidence required citations")
        }
        if parsed.citations.isEmpty {
            return CheckResult(name: name, passed: false, output: "result missing evidence citations")
        }
        let unknown = parsed.citations.filter { registry[$0] == nil }.uniquedPreservingOrder().sorted()
        if !unknown.isEmpty {
            return CheckResult(name: name, passed: false, output: "result used unknown evidence citations: \(unknown.joined(separator: ", "))")
        }
        return CheckResult(name: name, passed: true, output: "result cites rendered evidence")
    }

    package static func checkClaimCoverage(state: TaskState, name: String, parsed: ParsedValidationText) -> CheckResult {
        if evidenceRegistry(state).isEmpty {
            return CheckResult(name: name, passed: true, output: "no rendered evidence required claim coverage")
        }
        if parsed.claimUnits.isEmpty {
            return CheckResult(name: name, passed: false, output: "result contained no claim units")
        }
        for unit in parsed.claimUnits where unit.citations.isEmpty {
            return CheckResult(name: name, passed: false, output: "uncited claim unit: \(truncateForCheck(unit.text))")
        }
        return CheckResult(name: name, passed: true, output: "every claim unit carries evidence citations")
    }

    package static func checkUserEvidenceCited(state: TaskState, name: String, parsed: ParsedValidationText) -> CheckResult {
        let user = labelEvidence(prefix: "U", items: state.context.userEvidence)
        if user.isEmpty {
            return CheckResult(name: name, passed: true, output: "no user evidence required citations")
        }
        let cited = parsed.citations.contains { citation in
            citation.hasPrefix("[U") && user.contains { $0.label == citation }
        }
        return CheckResult(name: name, passed: cited, output: cited ? "result cites supplied evidence" : "result did not cite supplied evidence")
    }

    package static func checkRelevantEvidenceConflicts(state: TaskState, name: String, parsed: ParsedValidationText) -> CheckResult {
        let conflicts = relevantEvidenceConflicts(state: state)
        if conflicts.isEmpty {
            return CheckResult(name: name, passed: true, output: "no relevant evidence conflicts detected")
        }
        let labels = conflicts.flatMap { [$0.left.label, $0.right.label] }.uniquedPreservingOrder().sorted()
        if !parsed.conflictAcknowledged {
            return CheckResult(name: name, passed: false, output: "relevant evidence conflicts not acknowledged: \(labels.joined(separator: ", "))")
        }
        let cited = Set(parsed.citations)
        let missing = labels.filter { !cited.contains($0) }
        if !missing.isEmpty {
            return CheckResult(name: name, passed: false, output: "result did not cite conflicting evidence labels: \(missing.joined(separator: ", "))")
        }
        return CheckResult(name: name, passed: true, output: "relevant evidence conflicts were acknowledged conservatively")
    }

    package static func evidenceRegistry(_ state: TaskState) -> [String: String] {
        var output: [String: String] = [:]
        for ref in labelEvidence(prefix: "U", items: state.context.userEvidence) {
            output[ref.label] = ref.text
        }
        for ref in labelEvidence(prefix: "C", items: state.context.collectedEvidence) {
            output[ref.label] = ref.text
        }
        return output
    }

    package static func labelEvidence(prefix: String, items: [String]) -> [EvidenceRef] {
        let prefix = prefix.trimmed
        if prefix.isEmpty { return [] }
        var output: [EvidenceRef] = []
        var seen: Set<String> = []
        for raw in items {
            let text = raw.trimmed
            if text.isEmpty || seen.contains(text) { continue }
            seen.insert(text)
            output.append(EvidenceRef(label: "[\(prefix)\(output.count + 1)]", text: text))
        }
        return output
    }

    package static func relevantEvidenceConflicts(state: TaskState) -> [EvidenceConflict] {
        let refs = labelEvidence(prefix: "U", items: state.context.userEvidence) + labelEvidence(prefix: "C", items: state.context.collectedEvidence)
        let facts = refs.flatMap { extractFacts($0) }
        if facts.count < 2 { return [] }
        var output: [EvidenceConflict] = []
        var seen: Set<String> = []
        for leftIndex in facts.indices {
            for rightIndex in facts.indices where rightIndex > leftIndex {
                let left = facts[leftIndex]
                let right = facts[rightIndex]
                guard left.ref.label != right.ref.label,
                      left.key == right.key,
                      left.value != right.value
                else { continue }
                let labels = [left.ref.label, right.ref.label].sorted()
                let key = "\(left.key)|\(labels.joined(separator: "|"))"
                if !seen.contains(key) {
                    seen.insert(key)
                    output.append(EvidenceConflict(left: left.ref, right: right.ref))
                }
            }
        }
        return output
    }

    package static func extractFacts(_ ref: EvidenceRef) -> [EvidenceFact] {
        ValidationTextParser.default.claimUnits(ref.text).compactMap { unit in
            guard let separator = unit.text.firstIndex(of: ":") else { return nil }
            let key = String(unit.text[..<separator]).normalizedFactText
            let value = String(unit.text[unit.text.index(after: separator)...]).normalizedFactText
            if key.isEmpty || value.isEmpty { return nil }
            return EvidenceFact(ref: ref, key: key, value: value)
        }
    }

    package static func compactText(_ values: [String]) -> [String] {
        values.compacted()
    }

    package static func truncateForCheck(_ text: String) -> String {
        let text = text.trimmed
        if text.count <= 96 { return text }
        return String(text.prefix(95)) + "…"
    }
}

public struct EvidenceRef: Sendable, Equatable {
    public var label: String
    public var text: String
}

public struct EvidenceFact: Sendable, Equatable {
    public var ref: EvidenceRef
    public var key: String
    public var value: String
}

public struct EvidenceConflict: Sendable, Equatable {
    public var left: EvidenceRef
    public var right: EvidenceRef
}

public struct ParsedValidationText: Sendable, Equatable {
    public var raw: String
    public var stripped: String
    public var citations: [String]
    public var claimUnits: [ClaimUnit]
    public var conflictAcknowledged: Bool
}

public struct ClaimUnit: Sendable, Equatable {
    public var text: String
    public var citations: [String]
}

public struct ClaimLine: Sendable, Equatable {
    public var indent: Int
    public var text: String
    public var citations: [String]
}

public struct ClaimOutline: Sendable, Equatable {
    public var indent: Int
    public var label: String
}

public struct ValidationTextParser: Sendable {
    public static let `default` = ValidationTextParser()

    public init() {}

    public func citations(_ text: String) -> [String] {
        RegexHelper.matches(pattern: #"\[(?:U|C)\d+\]"#, in: text.trimmed).uniquedPreservingOrder()
    }

    public func stripCitations(_ text: String) -> String {
        RegexHelper.replace(pattern: #"\[(?:U|C)\d+\]"#, in: text, with: "").trimmed
    }

    public func analyze(_ text: String) -> ParsedValidationText {
        ParsedValidationText(
            raw: text,
            stripped: stripCitations(text),
            citations: citations(text),
            claimUnits: claimUnits(text),
            conflictAcknowledged: acknowledgesConflict(text)
        )
    }

    public func claimUnits(_ text: String) -> [ClaimUnit] {
        var output: [ClaimUnit] = []
        var outline: [ClaimOutline] = []
        for raw in text.trimmed.components(separatedBy: "\n") {
            let line = parseClaimLine(raw)
            if line.text.isEmpty { continue }
            outline = trimClaimOutline(outline, indent: line.indent)
            if let label = claimContainerLabel(line.text) {
                outline.append(ClaimOutline(indent: line.indent, label: label))
                continue
            }
            output.append(contentsOf: claimUnitsForLine(line.text, citations: line.citations, prefix: claimOutlineLabels(outline)))
        }
        return output
    }

    public func acknowledgesConflict(_ text: String) -> Bool {
        let normalized = stripCitations(text).lowercased()
        return ["conflict", "conflicting", "contradict", "inconsistent", "disagree", "cannot determine", "can't determine", "unclear", "mixed evidence"].contains { normalized.contains($0) }
    }

    public func parseClaimLine(_ raw: String) -> ClaimLine {
        let raw = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
        let citations = citations(raw)
        let withoutCitations = RegexHelper.replace(pattern: #"\[(?:U|C)\d+\]"#, in: raw, with: "")
        let withoutPrefix = RegexHelper.replace(pattern: #"^\[[^\]]+\]\s*"#, in: withoutCitations, with: "")
        let indent = leadingIndent(withoutPrefix)
        var text = withoutPrefix.trimmed
        if text.isEmpty { return ClaimLine(indent: 0, text: "", citations: []) }
        text = RegexHelper.replace(pattern: #"^(?:[-*+]|[0-9]+[.)])\s*"#, in: text, with: "").trimmed
        return ClaimLine(indent: indent, text: text, citations: citations)
    }

    public func leadingIndent(_ text: String) -> Int {
        var width = 0
        for character in text {
            if character == " " {
                width += 1
            } else if character == "\t" {
                width += 4
            } else {
                return width
            }
        }
        return width
    }

    public func trimClaimOutline(_ outline: [ClaimOutline], indent: Int) -> [ClaimOutline] {
        var output = outline
        while let last = output.last, last.indent >= indent {
            output.removeLast()
        }
        return output
    }

    public func claimOutlineLabels(_ outline: [ClaimOutline]) -> [String] {
        outline.map { $0.label.trimmed }.filter { !$0.isEmpty }
    }

    public func claimContainerLabel(_ line: String) -> String? {
        let line = line.trimmed
        guard line.hasSuffix(":") else { return nil }
        let label = String(line.dropLast()).trimmed
        guard !label.isEmpty,
              label.rangeOfCharacter(from: CharacterSet(charactersIn: ".?!")) == nil
        else { return nil }
        return label
    }

    public func claimUnitsForLine(_ line: String, citations: [String], prefix: [String]) -> [ClaimUnit] {
        var output: [ClaimUnit] = []
        for segment in splitClaimSegments(line) {
            if let field = splitFieldLine(segment) {
                let values = splitFactValues(field.value)
                for value in values.isEmpty ? [field.value.trimmed] : values {
                    var text = joinClaimPath(prefix, leaf: field.key)
                    if !value.isEmpty { text += ": \(value)" }
                    output.append(ClaimUnit(text: text, citations: citations))
                }
            } else {
                for part in splitClaimLine(segment) where !part.trimmed.isEmpty {
                    output.append(ClaimUnit(text: joinClaimPath(prefix, leaf: part), citations: citations))
                }
            }
        }
        if output.isEmpty && !line.trimmed.isEmpty {
            output.append(ClaimUnit(text: joinClaimPath(prefix, leaf: line), citations: citations))
        }
        return output
    }

    public func splitClaimSegments(_ line: String) -> [String] {
        let parts = line.split(separator: ";", omittingEmptySubsequences: true).map { String($0).trimmed }.filter { !$0.isEmpty }
        return parts.isEmpty ? [line.trimmed] : parts
    }

    public func splitFieldLine(_ line: String) -> (key: String, value: String)? {
        guard let separator = line.firstIndex(of: ":") else { return nil }
        let offset = line.distance(from: line.startIndex, to: separator)
        let key = String(line[..<separator]).trimmed
        let value = String(line[line.index(after: separator)...]).trimmed
        guard offset > 0,
              offset <= 64,
              !key.isEmpty,
              !value.isEmpty,
              key.rangeOfCharacter(from: CharacterSet(charactersIn: ".?!")) == nil
        else { return nil }
        return (key, value)
    }

    public func joinClaimPath(_ prefix: [String], leaf: String) -> String {
        (prefix + [leaf]).map { $0.trimmed }.filter { !$0.isEmpty }.joined(separator: " / ")
    }

    public func splitFactValues(_ value: String) -> [String] {
        var value = value.trimmed
        if value.isEmpty { return [] }
        value = RegexHelper.replace(pattern: #"\s+(?:and/or|and|or)\s+"#, in: value, with: ", ")
        value = value.replacingOccurrences(of: " / ", with: ", ").replacingOccurrences(of: " | ", with: ", ")
        return value.split(separator: ",", omittingEmptySubsequences: true)
            .map { String($0).trimmed.trimmedPrefix("-").trimmed }
            .filter { !$0.isEmpty }
    }

    public func splitClaimLine(_ line: String) -> [String] {
        let parts = line.split { character in
            character == "." || character == "?" || character == "!"
        }
        .map { String($0).trimmed.trimmedPrefix("-").trimmed }
        .filter { !$0.isEmpty }
        return parts.isEmpty ? [line] : parts
    }
}

package enum RegexHelper {
    static func matches(pattern: String, in text: String) -> [String] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return expression.matches(in: text, range: range).compactMap { match in
            Range(match.range, in: text).map { String(text[$0]) }
        }
    }

    static func replace(pattern: String, in text: String, with replacement: String) -> String {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return expression.stringByReplacingMatches(in: text, range: range, withTemplate: replacement)
    }

    static func contains(pattern: String, in text: String) -> Bool {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return false }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return expression.firstMatch(in: text, range: range) != nil
    }
}
