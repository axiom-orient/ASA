import Foundation
import ASACore

public enum FilePolicyDecision: String, Codable, Sendable, Equatable {
    case allow
    case deny
}

public struct FilePolicyRule: Codable, Sendable, Equatable {
    public var decision: FilePolicyDecision
    public var tool: String
    public var pathPrefix: String

    public init(decision: FilePolicyDecision, tool: String = "", pathPrefix: String = "") {
        self.decision = decision
        self.tool = tool.trimmingCharacters(in: .whitespacesAndNewlines)
        self.pathPrefix = pathPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private enum CodingKeys: String, CodingKey {
        case decision
        case tool
        case pathPrefix = "path_prefix"
    }
}

public struct FilePolicy: Codable, Sendable, Equatable {
    public var rules: [FilePolicyRule]

    public init(rules: [FilePolicyRule] = []) {
        self.rules = rules
    }

    public func authorize(tool: String, path: String) throws {
        let tool = tool.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = path.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = rules.filter { rule in
            let toolMatches = rule.tool.isEmpty || rule.tool == tool
            let pathMatches = rule.pathPrefix.isEmpty || path == rule.pathPrefix || path.hasPrefix(rule.pathPrefix.hasSuffix("/") ? rule.pathPrefix : rule.pathPrefix + "/")
            return toolMatches && pathMatches
        }
        if matching.contains(where: { $0.decision == .deny }) {
            throw Failure(code: "file_policy_denied", message: "file policy denied \(tool) for \(path)")
        }
        if matching.contains(where: { $0.decision == .allow }) {
            return
        }
        if !rules.isEmpty {
            throw Failure(code: "file_policy_denied", message: "file policy has no allow rule for \(tool) \(path)")
        }
    }
}
