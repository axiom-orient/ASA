import Foundation

public enum ActionParser {
    public static func parseSingle(_ raw: String) throws -> ParsedModelOutput {
        let text = raw.trimmed
        if text.isEmpty {
            return .finalText("")
        }
        if text.hasPrefix("{") {
            do {
                return .action(try parseProposal(text))
            } catch {
                if let extracted = firstValidProposal(in: text) {
                    return .action(extracted)
                }
                throw Failure(message: "invalid JSON action: \(error.localizedDescription)")
            }
        }
        if let extracted = firstValidProposal(in: text) {
            return .action(extracted)
        }
        return .finalText(text)
    }

    public static func parseProposal(_ raw: String) throws -> ActionProposal {
        let data = Data(raw.utf8)
        let decoder = JSONDecoder()
        let decoded = try decoder.decode(ActionProposal.self, from: data)
        return try TaskReducer.normalizeAction(decoded)
    }

    public static func validate(_ proposal: ActionProposal) throws {
        try TaskReducer.validateAction(proposal)
    }

    package static func firstValidProposal(in text: String) -> ActionProposal? {
        for candidate in objectCandidates(in: text) {
            if let proposal = try? parseProposal(candidate) {
                return proposal
            }
        }
        return nil
    }

    package static func objectCandidates(in text: String) -> [String] {
        let text = text.trimmed
        if text.isEmpty { return [] }

        var output: [String] = []
        var depth = 0
        var start: String.Index?
        var inString = false
        var escape = false
        var index = text.startIndex

        while index < text.endIndex {
            let character = text[index]
            if start != nil {
                if inString {
                    if escape {
                        escape = false
                    } else if character == "\\" {
                        escape = true
                    } else if character == "\"" {
                        inString = false
                    }
                } else {
                    switch character {
                    case "\"":
                        inString = true
                    case "{":
                        depth += 1
                    case "}":
                        depth -= 1
                        if depth == 0, let candidateStart = start {
                            output.append(String(text[candidateStart...index]))
                            start = nil
                            depth = 0
                            inString = false
                            escape = false
                        }
                    default:
                        break
                    }
                }
            } else if character == "{" {
                start = index
                depth = 1
                inString = false
                escape = false
            }
            index = text.index(after: index)
        }
        return output
    }
}
