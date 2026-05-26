import Foundation
import Dispatch
import ASACore

public struct ShellSkillExtensionConfig: Sendable, Equatable {
    public var enabled: Bool
    public var taskRoot: URL
    public var sessionID: String
    public var arguments: String
    public var allowCommands: [String]
    public var timeoutMilliseconds: Int
    public var maxOutputBytes: Int
    public var pluginRoots: [URL]

    public init(
        enabled: Bool = false,
        taskRoot: URL,
        sessionID: String,
        arguments: String,
        allowCommands: [String] = [],
        timeoutMilliseconds: Int = 30_000,
        maxOutputBytes: Int = 16 * 1024,
        pluginRoots: [URL] = []
    ) {
        self.enabled = enabled
        self.taskRoot = taskRoot
        self.sessionID = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.arguments = arguments
        self.allowCommands = allowCommands.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        self.timeoutMilliseconds = max(1, timeoutMilliseconds)
        self.maxOutputBytes = max(1, maxOutputBytes)
        self.pluginRoots = pluginRoots
    }
}

public struct ShellSkillExtensionResult: Sendable, Equatable {
    public var blocks: [SkillPromptBlock]
    public var contextText: String

    public init(blocks: [SkillPromptBlock], contextText: String = "") {
        self.blocks = blocks
        self.contextText = contextText
    }
}

public enum ShellSkillExtension {
    public static func apply(blocks: [SkillPromptBlock], config: ShellSkillExtensionConfig) throws -> ShellSkillExtensionResult {
        guard config.enabled else { return ShellSkillExtensionResult(blocks: blocks) }
        var updated = blocks
        for index in updated.indices {
            updated[index].rendered = try preprocessShell(in: updated[index], config: config)
        }
        let roots = Set(updated.map(\.pluginRoot).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } + config.pluginRoots.map(\.path))
        let context = try sessionHookContext(pluginRoots: roots.map { URL(fileURLWithPath: $0) }.sorted { $0.path < $1.path }, config: config)
        return ShellSkillExtensionResult(blocks: updated, contextText: context)
    }

    private static func preprocessShell(in block: SkillPromptBlock, config: ShellSkillExtensionConfig) throws -> String {
        var text = block.rendered
        text = try replaceInlineCommands(in: text, block: block, config: config)
        text = try replaceFencedCommands(in: text, block: block, config: config)
        return text
    }

    private static func replaceInlineCommands(in text: String, block: SkillPromptBlock, config: ShellSkillExtensionConfig) throws -> String {
        var output = ""
        var index = text.startIndex
        while index < text.endIndex {
            if text[index...].hasPrefix("!`") {
                let start = text.index(index, offsetBy: 2)
                guard let end = text[start...].firstIndex(of: "`") else {
                    output += String(text[index...])
                    break
                }
                let command = String(text[start..<end])
                let result = try runCommand(command, block: block, config: config, event: "inline-shell")
                output += result.output.trimmingCharacters(in: .whitespacesAndNewlines)
                index = text.index(after: end)
                continue
            }
            output.append(text[index])
            index = text.index(after: index)
        }
        return output
    }

    private static func replaceFencedCommands(in text: String, block: SkillPromptBlock, config: ShellSkillExtensionConfig) throws -> String {
        let lines = text.components(separatedBy: "\n")
        var output: [String] = []
        var index = 0
        while index < lines.count {
            if lines[index].trimmingCharacters(in: .whitespacesAndNewlines) != "```!" {
                output.append(lines[index])
                index += 1
                continue
            }
            var commandLines: [String] = []
            var cursor = index + 1
            while cursor < lines.count, lines[cursor].trimmingCharacters(in: .whitespacesAndNewlines) != "```" {
                commandLines.append(lines[cursor])
                cursor += 1
            }
            if cursor >= lines.count {
                throw Failure(code: "invalid_skill_shell", message: "unterminated ```! block in skill \(block.name)")
            }
            let result = try runCommand(commandLines.joined(separator: "\n"), block: block, config: config, event: "fenced-shell")
            output.append(result.output.trimmingCharacters(in: .whitespacesAndNewlines))
            index = cursor + 1
        }
        return output.joined(separator: "\n")
    }

    private static func sessionHookContext(pluginRoots: [URL], config: ShellSkillExtensionConfig) throws -> String {
        guard !pluginRoots.isEmpty else { return "" }
        var blocks: [String] = []
        for pluginRoot in pluginRoots {
            for event in ["SessionStart", "UserPromptSubmit"] {
                for hook in try loadSessionHooks(pluginRoot: pluginRoot, event: event) {
                    let result = try runShell(
                        command: expand(command: hook.command, pluginRoot: pluginRoot.path, config: config),
                        shell: hook.shell.isEmpty ? "bash" : hook.shell,
                        taskRoot: config.taskRoot,
                        stdin: sessionPayload(event: event, config: config),
                        timeoutMilliseconds: hook.timeout > 0 ? hook.timeout * 1000 : config.timeoutMilliseconds,
                        maxOutputBytes: config.maxOutputBytes,
                        environment: shellEnvironment(config: config, pluginRoot: pluginRoot.path)
                    )
                    if !result.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        blocks.append("[plugin-hook \(event)]\ncommand: \(hook.command)\noutput:\n\(result.output)")
                    }
                }
            }
        }
        if blocks.isEmpty { return "" }
        return "[SHELL EXTENSION CONTEXT]\n\n" + blocks.joined(separator: "\n\n")
    }

    private static func runCommand(_ rawCommand: String, block: SkillPromptBlock, config: ShellSkillExtensionConfig, event: String) throws -> ShellExecutionResult {
        let pluginRoot = block.pluginRoot
        let command = expand(command: rawCommand, pluginRoot: pluginRoot, config: config)
        guard isAllowed(command: command, allow: config.allowCommands) else {
            throw Failure(code: "shell_command_not_allowed", message: "shell command is not allowed")
        }
        return try runShell(
            command: command,
            shell: "bash",
            taskRoot: config.taskRoot,
            stdin: sessionPayload(event: event, config: config),
            timeoutMilliseconds: config.timeoutMilliseconds,
            maxOutputBytes: config.maxOutputBytes,
            environment: shellEnvironment(config: config, pluginRoot: pluginRoot)
        )
    }

    private static func expand(command: String, pluginRoot: String, config: ShellSkillExtensionConfig) -> String {
        var output = command
        let replacements = [
            "${CLAUDE_PROJECT_DIR}": quote(config.taskRoot.path),
            "$CLAUDE_PROJECT_DIR": quote(config.taskRoot.path),
            "${CLAUDE_SESSION_ID}": quote(config.sessionID),
            "$CLAUDE_SESSION_ID": quote(config.sessionID),
            "${CLAUDE_PLUGIN_ROOT}": quote(pluginRoot),
            "$CLAUDE_PLUGIN_ROOT": quote(pluginRoot),
            "$ARGUMENTS": quote(config.arguments)
        ]
        for key in replacements.keys.sorted(by: { $0.count > $1.count }) {
            output = output.replacingOccurrences(of: key, with: replacements[key] ?? "''")
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func sessionPayload(event: String, config: ShellSkillExtensionConfig) -> String {
        let body: [String: Any] = [
            "session_id": config.sessionID,
            "cwd": config.taskRoot.path,
            "hook_event_name": event,
            "prompt": config.arguments
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) else {
            return ""
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func loadSessionHooks(pluginRoot: URL, event: String) throws -> [SessionHook] {
        var refs: [String] = []
        var inline: [HookFile] = []
        let manifestPath = pluginRoot.appendingPathComponent(".claude-plugin/plugin.json")
        if FileManager.default.fileExists(atPath: manifestPath.path) {
            let data = try Data(contentsOf: manifestPath)
            if let object = try JSONSerialization.jsonObject(with: data) as? [String: Any], let hooks = object["hooks"] {
                if let value = hooks as? [String: Any] {
                    let hookData = try JSONSerialization.data(withJSONObject: value)
                    inline.append(try JSONDecoder().decode(HookFile.self, from: hookData))
                } else if let string = hooks as? String {
                    refs.append(string)
                } else if let array = hooks as? [String] {
                    refs.append(contentsOf: array)
                }
            }
        }
        let defaultPath = pluginRoot.appendingPathComponent("hooks/hooks.json")
        if FileManager.default.fileExists(atPath: defaultPath.path) {
            refs.append("./hooks/hooks.json")
        }
        for ref in refs {
            let clean = ref.trimmingCharacters(in: .whitespacesAndNewlines)
            guard clean.hasPrefix("./") else { continue }
            let path = pluginRoot.appendingPathComponent(String(clean.dropFirst(2))).standardizedFileURL
            guard FileManager.default.fileExists(atPath: path.path) else { continue }
            let data = try Data(contentsOf: path)
            inline.append(try JSONDecoder().decode(HookFile.self, from: data))
        }
        return inline.flatMap { file in
            (file.hooks[event] ?? []).flatMap(\.hooks).filter {
                let type = $0.type.trimmingCharacters(in: .whitespacesAndNewlines)
                return type.isEmpty || type == "command"
            }
        }
    }

    private static func runShell(
        command: String,
        shell: String,
        taskRoot: URL,
        stdin: String,
        timeoutMilliseconds: Int,
        maxOutputBytes: Int,
        environment: [String: String]
    ) throws -> ShellExecutionResult {
        #if os(iOS) || os(tvOS) || os(watchOS)
        throw Failure(code: "skill_shell_unavailable", message: "skill shell commands are unavailable on this platform")
        #else
        let executable: String
        switch shell {
        case "bash": executable = "/bin/bash"
        case "sh": executable = "/bin/sh"
        default:
            throw Failure(code: "unsupported_hook_shell", message: "unsupported hook shell \"\(shell)\"")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["-lc", command]
        process.currentDirectoryURL = taskRoot
        process.environment = environment
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        let stdinPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = stdinPipe
        let semaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in semaphore.signal() }
        try process.run()
        if !stdin.isEmpty {
            stdinPipe.fileHandleForWriting.write(Data(stdin.utf8))
        }
        try? stdinPipe.fileHandleForWriting.close()
        let timeout = DispatchTime.now() + .milliseconds(timeoutMilliseconds)
        if semaphore.wait(timeout: timeout) == .timedOut {
            process.terminate()
            throw Failure(code: "skill_shell_timeout", message: "skill shell command timed out")
        }
        return ShellExecutionResult(
            output: bounded(stdoutPipe.fileHandleForReading.readDataToEndOfFile(), maxBytes: maxOutputBytes),
            error: bounded(stderrPipe.fileHandleForReading.readDataToEndOfFile(), maxBytes: maxOutputBytes),
            exitCode: Int(process.terminationStatus)
        )
        #endif
    }

    private static func shellEnvironment(config: ShellSkillExtensionConfig, pluginRoot: String) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["CLAUDE_PROJECT_DIR"] = config.taskRoot.path
        env["CLAUDE_SESSION_ID"] = config.sessionID
        env["CLAUDE_PLUGIN_ROOT"] = pluginRoot
        return env
    }

    private static func bounded(_ data: Data, maxBytes: Int) -> String {
        String(decoding: data.prefix(maxBytes), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isAllowed(command: String, allow: [String]) -> Bool {
        let clean = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        if allow.contains(where: { $0 == "*" || $0.caseInsensitiveCompare("Bash") == .orderedSame || $0 == clean }) {
            return true
        }
        let parts = splitSubcommands(clean)
        guard !parts.isEmpty else { return false }
        for part in parts {
            if !allow.contains(where: { matches(command: part, pattern: $0) }) {
                return false
            }
        }
        return true
    }

    private static func matches(command: String, pattern: String) -> Bool {
        let clean = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean == "*" || clean == command || clean.caseInsensitiveCompare("Bash") == .orderedSame {
            return true
        }
        guard clean.hasPrefix("Bash("), clean.hasSuffix(")") else {
            return clean.hasSuffix("*") ? command.hasPrefix(String(clean.dropLast())) : false
        }
        let spec = String(clean.dropFirst(5).dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        if spec == "*" || spec == command {
            return true
        }
        if spec.hasSuffix(":*") {
            let prefix = String(spec.dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
            return command == prefix || command.hasPrefix(prefix + " ")
        }
        let pattern = "^" + NSRegularExpression.escapedPattern(for: spec).replacingOccurrences(of: "\\*", with: ".*") + "$"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        return regex.firstMatch(in: command, range: NSRange(command.startIndex..., in: command)) != nil
    }

    private static func splitSubcommands(_ command: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var inSingle = false
        var inDouble = false
        var escaped = false
        let characters = Array(command)
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if escaped {
                current.append(character)
                escaped = false
            } else if character == "\\" {
                current.append(character)
                escaped = true
            } else if character == "'" && !inDouble {
                current.append(character)
                inSingle.toggle()
            } else if character == "\"" && !inSingle {
                current.append(character)
                inDouble.toggle()
            } else if !inSingle && !inDouble && (character == ";" || character == "\n") {
                flush(&parts, &current)
            } else if !inSingle && !inDouble && index + 1 < characters.count && ((character == "&" && characters[index + 1] == "&") || (character == "|" && characters[index + 1] == "|")) {
                flush(&parts, &current)
                index += 1
            } else {
                current.append(character)
            }
            index += 1
        }
        flush(&parts, &current)
        return parts
    }

    private static func flush(_ parts: inout [String], _ current: inout String) {
        let clean = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty {
            parts.append(clean)
        }
        current.removeAll(keepingCapacity: true)
    }

    private static func quote(_ value: String) -> String {
        if value.isEmpty { return "''" }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

private struct HookFile: Decodable {
    var hooks: [String: [HookMatcher]]
}

private struct HookMatcher: Decodable {
    var matcher: String
    var hooks: [SessionHook]
}

private struct SessionHook: Decodable {
    var type: String
    var command: String
    var shell: String
    var timeout: Int

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.type = try container.decodeIfPresent(String.self, forKey: .type) ?? ""
        self.command = try container.decodeIfPresent(String.self, forKey: .command) ?? ""
        self.shell = try container.decodeIfPresent(String.self, forKey: .shell) ?? ""
        self.timeout = try container.decodeIfPresent(Int.self, forKey: .timeout) ?? 0
    }

    private enum CodingKeys: String, CodingKey {
        case type, command, shell, timeout
    }
}

private struct ShellExecutionResult: Sendable, Equatable {
    var output: String
    var error: String
    var exitCode: Int
}
