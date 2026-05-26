import Foundation
import ASACore

public struct EvidenceLimits: Codable, Sendable, Equatable {
    public var maxItems: Int
    public var maxBytesPerItem: Int
    public var maxFileBytes: Int

    public init(maxItems: Int = 20, maxBytesPerItem: Int = 4_096, maxFileBytes: Int = 256 * 1024) {
        self.maxItems = max(1, maxItems)
        self.maxBytesPerItem = max(1, maxBytesPerItem)
        self.maxFileBytes = max(1, maxFileBytes)
    }
}

public struct LocalEvidencePort: TaskEvidencePort {
    private let resolver: WorkspacePathResolver
    private let policy: FilePolicy
    private let limits: EvidenceLimits

    public init(taskRoot: String, policy: FilePolicy = FilePolicy(), limits: EvidenceLimits = EvidenceLimits()) throws {
        self.resolver = try WorkspacePathResolver(taskRoot: taskRoot)
        self.policy = policy
        self.limits = limits
    }

    public func read(_ command: ReadEvidenceCommand) async throws -> [String] {
        let path = try authorizeAndResolve(tool: "evidence_read", userPath: command.path)
        let content = try readUTF8(path)
        let lines = content.components(separatedBy: .newlines)
        let offset = max(0, command.offset)
        let limit = command.limit > 0 ? command.limit : limits.maxItems
        let selected = Array(lines.dropFirst(offset).prefix(limit)).joined(separator: "\n")
        return [clip("\(path.displayPath):\n\(selected)")]
    }

    public func grep(_ command: GrepEvidenceCommand) async throws -> [String] {
        let regex = try NSRegularExpression(pattern: command.pattern)
        let files = try filesMatching(glob: command.glob)
        var results: [String] = []
        for file in files {
            let content = try readUTF8(file)
            for (index, line) in content.components(separatedBy: .newlines).enumerated() {
                let range = NSRange(line.startIndex..<line.endIndex, in: line)
                if regex.firstMatch(in: line, range: range) != nil {
                    results.append(clip("\(file.displayPath):\(index + 1): \(line)"))
                    if results.count >= limits.maxItems { return results }
                }
            }
        }
        return results
    }

    public func glob(_ command: GlobEvidenceCommand) async throws -> [String] {
        try filesMatching(glob: command.pattern).prefix(limits.maxItems).map { $0.displayPath }
    }

    public func semanticSearch(_ command: SemanticSearchCommand) async throws -> [String] {
        let query = command.query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if query.isEmpty { throw Failure(code: "invalid_evidence_query", message: "semantic search query is required") }
        let limit = command.limit > 0 ? min(command.limit, limits.maxItems) : limits.maxItems
        let files = try filesMatching(glob: command.glob)
        var results: [String] = []
        for file in files {
            let content = try readUTF8(file)
            if content.lowercased().contains(query) {
                results.append(clip("\(file.displayPath): \(content)"))
                if results.count >= limit { return results }
            }
        }
        return results
    }

    private func authorizeAndResolve(tool: String, userPath: String) throws -> ResolvedWorkspacePath {
        let path = try resolver.resolve(userPath)
        try policy.authorize(tool: tool, path: path.displayPath)
        return path
    }

    private func filesMatching(glob rawGlob: String) throws -> [ResolvedWorkspacePath] {
        let root = resolver.taskRoot
        let enumerator = FileManager.default.enumerator(atPath: root)
        var output: [ResolvedWorkspacePath] = []
        let glob = rawGlob.trimmingCharacters(in: .whitespacesAndNewlines)
        while let raw = enumerator?.nextObject() as? String {
            let full = URL(fileURLWithPath: root).appendingPathComponent(raw).path
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: full, isDirectory: &isDirectory), !isDirectory.boolValue else { continue }
            if !glob.isEmpty && !matchesGlob(path: raw, glob: glob) { continue }
            let resolved = try authorizeAndResolve(tool: "evidence_read", userPath: raw)
            output.append(resolved)
            if output.count >= limits.maxItems { break }
        }
        return output.sorted { $0.displayPath < $1.displayPath }
    }

    private func matchesGlob(path: String, glob: String) -> Bool {
        if glob == "**/*" || glob == "*" { return true }
        if glob.hasPrefix("**/*.") {
            return path.hasSuffix(String(glob.dropFirst(4)))
        }
        if glob.hasPrefix("*.") {
            return URL(fileURLWithPath: path).lastPathComponent.hasSuffix(String(glob.dropFirst(1)))
        }
        if glob.contains("*") {
            let parts = glob.split(separator: "*", omittingEmptySubsequences: false).map(String.init)
            var cursor = path.startIndex
            for part in parts where !part.isEmpty {
                guard let range = path[cursor...].range(of: part) else { return false }
                cursor = range.upperBound
            }
            return true
        }
        return path == glob
    }

    private func readUTF8(_ path: ResolvedWorkspacePath) throws -> String {
        let url = URL(fileURLWithPath: path.absolutePath)
        let values = try url.resourceValues(forKeys: [.fileSizeKey])
        if let size = values.fileSize, size > limits.maxFileBytes {
            throw Failure(code: "evidence_file_too_large", message: "evidence file exceeded byte limit: \(path.displayPath)")
        }
        let data = try Data(contentsOf: url)
        guard let text = String(data: data, encoding: .utf8) else {
            throw Failure(code: "non_utf8_file", message: "file is not utf-8: \(path.displayPath)")
        }
        return text
    }

    private func clip(_ value: String) -> String {
        let data = Data(value.utf8)
        if data.count <= limits.maxBytesPerItem { return value }
        let prefix = String(decoding: data.prefix(limits.maxBytesPerItem), as: UTF8.self)
        return prefix + "\n[truncated]"
    }
}
