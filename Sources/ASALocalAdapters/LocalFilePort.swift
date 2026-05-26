import Foundation
import ASACore

public struct FileContentLimits: Codable, Sendable, Equatable {
    public var maxSnapshotBytes: Int

    public init(maxSnapshotBytes: Int = 128 * 1024) {
        self.maxSnapshotBytes = max(1, maxSnapshotBytes)
    }
}

public actor LocalFilePort: TaskFilePort {
    private let resolver: WorkspacePathResolver
    private let policy: FilePolicy
    private let limits: FileContentLimits
    private var readDigests: [String: String]

    public init(taskRoot: String, policy: FilePolicy = FilePolicy(), limits: FileContentLimits = FileContentLimits()) throws {
        self.resolver = try WorkspacePathResolver(taskRoot: taskRoot)
        self.policy = policy
        self.limits = limits
        self.readDigests = [:]
    }

    public func read(_ command: ReadFileCommand) async throws -> FileSnapshot {
        let path = try authorizeAndResolve(tool: "read", userPath: command.path)
        let snapshot = try snapshot(path)
        readDigests[path.displayPath] = snapshot.digest
        return snapshot
    }

    public func write(_ command: WriteFileCommand) async throws -> FileSnapshot {
        let path = try authorizeAndResolve(tool: "write", userPath: command.path)
        try ensureFreshForExistingFile(path)
        try FileManager.default.createDirectory(atPath: URL(fileURLWithPath: path.absolutePath).deletingLastPathComponent().path, withIntermediateDirectories: true)
        try command.content.write(toFile: path.absolutePath, atomically: true, encoding: .utf8)
        let written = try snapshot(path)
        readDigests[path.displayPath] = written.digest
        return written
    }

    public func edit(_ command: EditFileCommand) async throws -> FileSnapshot {
        let path = try authorizeAndResolve(tool: "edit", userPath: command.path)
        try ensureFreshForExistingFile(path)
        let current = try String(contentsOfFile: path.absolutePath, encoding: .utf8)
        let edited = try replaceExactlyOnce(in: current, oldString: command.oldString, newString: command.newString)
        try edited.write(toFile: path.absolutePath, atomically: true, encoding: .utf8)
        let written = try snapshot(path)
        readDigests[path.displayPath] = written.digest
        return written
    }

    public func multiEdit(_ command: MultiEditFileCommand) async throws -> FileSnapshot {
        let path = try authorizeAndResolve(tool: "multiedit", userPath: command.path)
        try ensureFreshForExistingFile(path)
        var current = try String(contentsOfFile: path.absolutePath, encoding: .utf8)
        for (index, edit) in command.edits.enumerated() {
            do {
                current = try replaceExactlyOnce(in: current, oldString: edit.oldString, newString: edit.newString)
            } catch let failure as Failure {
                throw Failure(code: failure.code, message: "edit \(index): \(failure.message)")
            }
        }
        try current.write(toFile: path.absolutePath, atomically: true, encoding: .utf8)
        let written = try snapshot(path)
        readDigests[path.displayPath] = written.digest
        return written
    }

    private func authorizeAndResolve(tool: String, userPath: String) throws -> ResolvedWorkspacePath {
        let path = try resolver.resolve(userPath)
        try policy.authorize(tool: tool, path: path.displayPath)
        return path
    }

    private func ensureFreshForExistingFile(_ path: ResolvedWorkspacePath) throws {
        guard FileManager.default.fileExists(atPath: path.absolutePath) else { return }
        guard let expected = readDigests[path.displayPath] else {
            throw Failure(code: "fresh_read_required", message: "existing file requires a fresh read before mutation")
        }
        let current = try snapshot(path).digest
        if current != expected {
            throw Failure(code: "stale_file_snapshot", message: "file changed since last read: \(path.displayPath)")
        }
    }

    private func replaceExactlyOnce(in current: String, oldString: String, newString: String) throws -> String {
        if oldString.isEmpty {
            throw Failure(code: "invalid_edit", message: "old_string is required")
        }
        let matches = current.ranges(of: oldString)
        if matches.isEmpty {
            throw Failure(code: "edit_not_found", message: "old_string was not found")
        }
        if matches.count > 1 {
            throw Failure(code: "ambiguous_edit", message: "old_string appears more than once")
        }
        return current.replacingCharacters(in: matches[0], with: newString)
    }

    private func snapshot(_ path: ResolvedWorkspacePath) throws -> FileSnapshot {
        let data = try Data(contentsOf: URL(fileURLWithPath: path.absolutePath))
        guard let content = String(data: data, encoding: .utf8) else {
            throw Failure(code: "non_utf8_file", message: "file is not utf-8: \(path.displayPath)")
        }
        let compacted = compactSnapshotContent(content, byteSize: data.count)
        return FileSnapshot(
            path: path.displayPath,
            content: compacted.content,
            digest: Self.digest(data),
            byteSize: data.count,
            lineCount: content.split(separator: "\n", omittingEmptySubsequences: false).count,
            compacted: compacted.compacted
        )
    }

    private func compactSnapshotContent(_ content: String, byteSize: Int) -> (content: String, compacted: Bool) {
        if byteSize <= limits.maxSnapshotBytes { return (content, false) }
        let data = Data(content.utf8)
        let clipped = String(decoding: data.prefix(limits.maxSnapshotBytes), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (clipped + "\n[file content truncated: snapshot byte budget exceeded]", true)
    }

    public static func digest(_ data: Data) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in data {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return String(format: "%016llx", hash)
    }
}

private extension String {
    func ranges(of search: String) -> [Range<String.Index>] {
        var output: [Range<String.Index>] = []
        var start = startIndex
        while start < endIndex, let range = self[start..<endIndex].range(of: search) {
            output.append(range)
            start = range.upperBound
        }
        return output
    }
}
