import Foundation
import ASACore

struct ParsedSkillMarkdown: Sendable, Equatable {
    var metadata: [String: String]
    var listMetadata: [String: [String]]
    var body: String
}

struct SkillMarkdownParser: Sendable {
    var allowEmptyKeys = false

    func parse(_ raw: String, requireFrontmatter: Bool) throws -> ParsedSkillMarkdown {
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: CharacterSet(charactersIn: "\u{feff}"))
        let lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespacesAndNewlines) == "---" else {
            if requireFrontmatter {
                throw Failure(code: "invalid_skill_frontmatter", message: "SKILL.md must start with YAML frontmatter")
            }
            return ParsedSkillMarkdown(metadata: [:], listMetadata: [:], body: text)
        }
        guard let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines) == "---" }) else {
            throw Failure(code: "invalid_skill_frontmatter", message: "skill frontmatter is not closed")
        }
        let front = lines[1..<end].joined(separator: "\n")
        let body = lines[(end + 1)...].joined(separator: "\n")
        let parsed = try parseSimpleFrontmatter(front)
        return ParsedSkillMarkdown(metadata: parsed.metadata, listMetadata: parsed.lists, body: body)
    }

    private func parseSimpleFrontmatter(_ raw: String) throws -> (metadata: [String: String], lists: [String: [String]]) {
        let lines = raw.components(separatedBy: "\n")
        var output: [String: String] = [:]
        var lists: [String: [String]] = [:]
        var index = 0
        while index < lines.count {
            let clean = lines[index].trimmingCharacters(in: .whitespacesAndNewlines)
            if clean.isEmpty || clean.hasPrefix("#") {
                index += 1
                continue
            }
            guard let colon = clean.firstIndex(of: ":") else {
                throw Failure(code: "invalid_skill_frontmatter", message: "expected key: value at frontmatter line \(index + 1)")
            }
            let key = String(clean[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
            if key.isEmpty && !allowEmptyKeys {
                throw Failure(code: "invalid_skill_frontmatter", message: "empty frontmatter key at line \(index + 1)")
            }
            let rawValue = String(clean[clean.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if rawValue.isEmpty {
                var values: [String] = []
                var cursor = index + 1
                while cursor < lines.count {
                    let item = lines[cursor].trimmingCharacters(in: .whitespacesAndNewlines)
                    if item.isEmpty || item.hasPrefix("#") {
                        cursor += 1
                        continue
                    }
                    guard item.hasPrefix("- ") else { break }
                    values.append(stripScalar(String(item.dropFirst(2))))
                    cursor += 1
                }
                let compact = values.compacted()
                if compact.isEmpty {
                    output[key] = ""
                    index += 1
                } else {
                    lists[key] = compact
                    output[key] = compact.joined(separator: " ")
                    index = cursor
                }
                continue
            }
            if rawValue.hasPrefix("[") && rawValue.hasSuffix("]") {
                let inside = String(rawValue.dropFirst().dropLast())
                let values = splitCommaSeparated(inside).map(stripScalar).compacted()
                lists[key] = values
                output[key] = values.joined(separator: " ")
            } else {
                output[key] = stripScalar(rawValue)
            }
            index += 1
        }
        return (output, lists)
    }

    private func splitCommaSeparated(_ raw: String) -> [String] {
        raw.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
    }

    private func stripScalar(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
    }

}
