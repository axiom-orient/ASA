import Foundation
import ASACore

public struct DeterministicModelPort: TaskModelPort {
    public init() {}

    public func complete(_ command: ModelCommand) async throws -> ParsedModelOutput {
        if command.purpose.trimmingCharacters(in: .whitespacesAndNewlines) == "act" {
            let goal = command.input.goal.trimmingCharacters(in: .whitespacesAndNewlines)
            if let exact = exactReply(goal) {
                return .finalText(exact)
            }
            return .finalText(goal.isEmpty ? "deterministic provider completed" : goal)
        }
        return .finalText(command.input.goal)
    }

    private func exactReply(_ goal: String) -> String? {
        let patterns = [
            #"(?i)reply with exactly\s+["']?([^"'\n]+)["']?"#,
            #"(?i)return exactly\s+["']?([^"'\n]+)["']?"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(goal.startIndex..<goal.endIndex, in: goal)
            guard let match = regex.firstMatch(in: goal, range: range),
                  match.numberOfRanges > 1,
                  let capture = Range(match.range(at: 1), in: goal) else { continue }
            let value = String(goal[capture]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty {
                return value
            }
        }
        return nil
    }
}
