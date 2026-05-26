import Foundation
import ASACore

public struct ResolvedWorkspacePath: Sendable, Equatable {
    public var root: String
    public var displayPath: String
    public var absolutePath: String

    public init(root: String, displayPath: String, absolutePath: String) {
        self.root = root
        self.displayPath = displayPath
        self.absolutePath = absolutePath
    }
}

public struct WorkspacePathResolver: Sendable {
    public var taskRoot: String

    public init(taskRoot: String) throws {
        let root = taskRoot.trimmingCharacters(in: .whitespacesAndNewlines)
        if root.isEmpty { throw Failure(code: "invalid_task_root", message: "task root is required") }
        self.taskRoot = URL(fileURLWithPath: root).resolvingSymlinksInPath().standardizedFileURL.path
    }

    public func resolve(_ userPath: String) throws -> ResolvedWorkspacePath {
        let display = try normalizeRelativePath(userPath)
        let rootURL = URL(fileURLWithPath: taskRoot, isDirectory: true).resolvingSymlinksInPath().standardizedFileURL
        let components = display.split(separator: "/").map(String.init)
        var existingURL = rootURL
        var remaining = components
        while !FileManager.default.fileExists(atPath: existingURL.appendingPathComponent(remaining.joined(separator: "/")).path), !remaining.isEmpty {
            remaining.removeLast()
        }
        if !remaining.isEmpty {
            existingURL = existingURL.appendingPathComponent(remaining.joined(separator: "/"))
            let tailCount = components.count - remaining.count
            remaining = Array(components.suffix(tailCount))
        } else {
            remaining = components
        }
        let resolvedPrefix = existingURL.resolvingSymlinksInPath().standardizedFileURL
        let absolute = remaining.reduce(resolvedPrefix) { partial, component in
            partial.appendingPathComponent(component)
        }.standardizedFileURL.path
        try ensureContained(root: rootURL.path, absolute: absolute)
        return ResolvedWorkspacePath(root: rootURL.path, displayPath: display, absolutePath: absolute)
    }

    private func normalizeRelativePath(_ raw: String) throws -> String {
        let path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.isEmpty { throw Failure(code: "invalid_path", message: "path is required") }
        if path.hasPrefix("/") { throw Failure(code: "path_escape", message: "absolute paths are not allowed") }
        var output: [String] = []
        for component in path.split(separator: "/").map(String.init) {
            if component.isEmpty || component == "." { continue }
            if component == ".." {
                if output.isEmpty { throw Failure(code: "path_escape", message: "path escapes task root") }
                output.removeLast()
            } else {
                output.append(component)
            }
        }
        if output.isEmpty { throw Failure(code: "invalid_path", message: "path resolves to task root") }
        return output.joined(separator: "/")
    }

    private func ensureContained(root: String, absolute: String) throws {
        if absolute == root { return }
        let prefix = root.hasSuffix("/") ? root : root + "/"
        if !absolute.hasPrefix(prefix) {
            throw Failure(code: "path_escape", message: "path escapes task root")
        }
    }
}
