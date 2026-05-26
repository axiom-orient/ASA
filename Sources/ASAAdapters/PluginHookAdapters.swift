import Foundation
import Dispatch
import ASACore

public struct ToolHookPluginConfig: Sendable, Equatable {
    public var pluginRoots: [URL]
    public var taskRoot: URL
    public var sessionID: String
    public var arguments: String
    public var timeoutMilliseconds: Int
    public var maxOutputBytes: Int
    public var maxHookFileBytes: Int

    public init(
        pluginRoots: [URL] = [],
        taskRoot: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath),
        sessionID: String = "",
        arguments: String = "",
        timeoutMilliseconds: Int = 30_000,
        maxOutputBytes: Int = 16 * 1024,
        maxHookFileBytes: Int = 256 * 1024
    ) {
        self.pluginRoots = pluginRoots
        self.taskRoot = taskRoot
        self.sessionID = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.arguments = arguments
        self.timeoutMilliseconds = max(1, timeoutMilliseconds)
        self.maxOutputBytes = max(1, maxOutputBytes)
        self.maxHookFileBytes = max(1, maxHookFileBytes)
    }
}

public struct ShellToolHookConfig: Sendable, Equatable {
    public var plugin: ToolHookPluginConfig
    public var allowCommands: [String]

    public init(plugin: ToolHookPluginConfig = ToolHookPluginConfig(), allowCommands: [String] = []) {
        self.plugin = plugin
        self.allowCommands = allowCommands.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}

public struct HTTPToolHookConfig: Sendable, Equatable {
    public var plugin: ToolHookPluginConfig
    public var maxResponseBytes: Int

    public init(plugin: ToolHookPluginConfig = ToolHookPluginConfig(), maxResponseBytes: Int = 16 * 1024) {
        self.plugin = plugin
        self.maxResponseBytes = max(1, maxResponseBytes)
    }
}

public struct ModelToolHookConfig: Sendable, Equatable {
    public var plugin: ToolHookPluginConfig
    public var maxPromptBytes: Int

    public init(plugin: ToolHookPluginConfig = ToolHookPluginConfig(), maxPromptBytes: Int = 64 * 1024) {
        self.plugin = plugin
        self.maxPromptBytes = max(1, maxPromptBytes)
    }
}

public struct CompositeToolHookPort: ToolHookPort {
    private let ports: [any ToolHookPort]

    public init(_ ports: [any ToolHookPort]) {
        self.ports = ports
    }

    public func beforeToolUse(_ event: ToolHookEvent) async throws -> ToolHookResult {
        try await firstBlockingResult { try await $0.beforeToolUse(event.withEvent(.preToolUse)) }
    }

    public func afterToolUse(_ event: ToolHookEvent) async throws -> ToolHookResult {
        try await firstBlockingResult { try await $0.afterToolUse(event.withEvent(.postToolUse)) }
    }

    public func afterToolUseFailure(_ event: ToolHookEvent) async throws -> ToolHookResult {
        try await firstBlockingResult { try await $0.afterToolUseFailure(event.withEvent(.postToolUseFailure)) }
    }

    private func firstBlockingResult(_ run: (any ToolHookPort) async throws -> ToolHookResult) async throws -> ToolHookResult {
        var message = ""
        for port in ports {
            let result = try await run(port)
            if result.block { return result }
            if message.isEmpty { message = result.message.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        return ToolHookResult(message: message)
    }
}

public struct HTTPToolHookPort: ToolHookPort {
    private let config: HTTPToolHookConfig
    private let transport: any HTTPTransport

    public init(config: HTTPToolHookConfig, transport: any HTTPTransport = URLSessionHTTPTransport()) {
        self.config = config
        self.transport = transport
    }

    public func beforeToolUse(_ event: ToolHookEvent) async throws -> ToolHookResult {
        try await run(event.withEvent(.preToolUse))
    }

    public func afterToolUse(_ event: ToolHookEvent) async throws -> ToolHookResult {
        try await run(event.withEvent(.postToolUse))
    }

    public func afterToolUseFailure(_ event: ToolHookEvent) async throws -> ToolHookResult {
        try await run(event.withEvent(.postToolUseFailure))
    }

    private func run(_ event: ToolHookEvent) async throws -> ToolHookResult {
        let files = try PluginHookFileLoader.load(pluginRoots: config.plugin.pluginRoots, maxBytes: config.plugin.maxHookFileBytes)
        return try await PluginHookExecution.runAsyncHandlers(files: files, event: event, type: "http") { handler in
            guard let url = URL(string: handler.url.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                return ToolHookResult()
            }
            let body = try PluginHookPayload.inputJSON(event: event, cwd: "", arguments: config.plugin.arguments)
            let request = HTTPRequest(
                url: url,
                method: "POST",
                headers: httpHeaders(handler),
                body: body,
                timeoutMilliseconds: handler.timeoutMilliseconds(defaultValue: config.plugin.timeoutMilliseconds)
            )
            let response = try await transport.send(request)
            guard (200..<300).contains(response.statusCode) else { return ToolHookResult() }
            let text = String(decoding: response.body.prefix(config.maxResponseBytes), as: UTF8.self)
            return PluginHookDecisionParser.result(event: event.event, text: text)
        }
    }

    private func httpHeaders(_ handler: PluginHookHandler) -> [String: String] {
        var headers = ["Content-Type": "application/json"]
        for key in handler.headers.keys.sorted() {
            let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanKey.isEmpty, let value = handler.headers[key] else { continue }
            headers[cleanKey] = PluginHookEnvironment.interpolate(value, allowed: handler.allowedEnvVars)
        }
        return headers
    }
}

public struct ModelToolHookPort: ToolHookPort {
    private let config: ModelToolHookConfig
    private let model: any TaskModelPort

    public init(config: ModelToolHookConfig, model: any TaskModelPort) {
        self.config = config
        self.model = model
    }

    public func beforeToolUse(_ event: ToolHookEvent) async throws -> ToolHookResult {
        try await run(event.withEvent(.preToolUse))
    }

    public func afterToolUse(_ event: ToolHookEvent) async throws -> ToolHookResult {
        try await run(event.withEvent(.postToolUse))
    }

    public func afterToolUseFailure(_ event: ToolHookEvent) async throws -> ToolHookResult {
        try await run(event.withEvent(.postToolUseFailure))
    }

    private func run(_ event: ToolHookEvent) async throws -> ToolHookResult {
        let files = try PluginHookFileLoader.load(pluginRoots: config.plugin.pluginRoots, maxBytes: config.plugin.maxHookFileBytes)
        return try await PluginHookExecution.runAsyncHandlers(files: files, event: event, type: "model") { handler in
            let prompt = try PluginHookPayload.modelPrompt(template: handler.prompt, event: event, maxBytes: config.maxPromptBytes)
            let command = ModelCommand(
                purpose: "hook",
                input: PromptInput(goal: prompt, taskRoot: config.plugin.taskRoot.path),
                key: "hook:\(event.event.rawValue):\(event.toolName)",
                timeoutMilliseconds: handler.timeoutMilliseconds(defaultValue: config.plugin.timeoutMilliseconds)
            )
            let output = try await model.complete(command)
            let text: String
            switch output {
            case .finalText(let value): text = value
            case .action(let action): text = "{\"decision\":\"block\",\"reason\":\"model hook returned action \(action.type.rawValue)\"}"
            }
            return PluginHookDecisionParser.result(event: event.event, text: text)
        }
    }
}

public struct ShellToolHookPort: ToolHookPort {
    private let config: ShellToolHookConfig

    public init(config: ShellToolHookConfig) {
        self.config = config
    }

    public func beforeToolUse(_ event: ToolHookEvent) async throws -> ToolHookResult {
        try run(event.withEvent(.preToolUse))
    }

    public func afterToolUse(_ event: ToolHookEvent) async throws -> ToolHookResult {
        try run(event.withEvent(.postToolUse))
    }

    public func afterToolUseFailure(_ event: ToolHookEvent) async throws -> ToolHookResult {
        try run(event.withEvent(.postToolUseFailure))
    }

    private func run(_ event: ToolHookEvent) throws -> ToolHookResult {
        let files = try PluginHookFileLoader.load(pluginRoots: config.plugin.pluginRoots, maxBytes: config.plugin.maxHookFileBytes)
        var message = ""
        for handler in PluginHookMatcherEngine.handlers(files: files, event: event, type: "command") {
            let command = PluginHookShell.expand(command: handler.command, pluginRoot: handler.pluginRoot, config: config.plugin)
            guard PluginHookShell.isAllowed(command: command, allow: config.allowCommands) else {
                return ToolHookResult(block: true, message: "shell command is not allowed")
            }
            let shell = handler.shell.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "bash" : handler.shell.trimmingCharacters(in: .whitespacesAndNewlines)
            let stdin = try String(decoding: PluginHookPayload.inputJSON(event: event, cwd: config.plugin.taskRoot.path, arguments: config.plugin.arguments), as: UTF8.self)
            let result = try PluginHookShell.run(
                command: command,
                shell: shell,
                taskRoot: config.plugin.taskRoot,
                stdin: stdin,
                timeoutMilliseconds: handler.timeoutMilliseconds(defaultValue: config.plugin.timeoutMilliseconds),
                maxOutputBytes: config.plugin.maxOutputBytes,
                environment: PluginHookShell.environment(config: config.plugin, pluginRoot: handler.pluginRoot)
            )
            if result.exitCode == 2 && event.event == .preToolUse {
                return ToolHookResult(block: true, message: result.stderr.isEmpty ? "hook exited 2" : result.stderr)
            }
            if result.exitCode == 0 {
                let decision = PluginHookDecisionParser.result(event: event.event, text: result.stdout)
                if decision.block { return decision }
                if message.isEmpty { message = decision.message.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
        }
        return ToolHookResult(message: message)
    }
}

private struct PluginHookFile: Decodable, Sendable, Equatable {
    var hooks: [String: [PluginHookMatcher]]

    init(hooks: [String: [PluginHookMatcher]] = [:]) {
        self.hooks = hooks
    }
}

private struct PluginHookMatcher: Decodable, Sendable, Equatable {
    var matcher: String
    var hooks: [PluginHookHandler]

    init(matcher: String = "", hooks: [PluginHookHandler] = []) {
        self.matcher = matcher
        self.hooks = hooks
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.matcher = try container.decodeIfPresent(String.self, forKey: .matcher) ?? ""
        self.hooks = try container.decodeIfPresent([PluginHookHandler].self, forKey: .hooks) ?? []
    }

    func withPluginRoot(_ root: String) -> PluginHookMatcher {
        PluginHookMatcher(matcher: matcher, hooks: hooks.map { $0.withPluginRoot(root) })
    }

    private enum CodingKeys: String, CodingKey { case matcher, hooks }
}

private struct PluginHookHandler: Decodable, Sendable, Equatable {
    var type: String
    var command: String
    var shell: String
    var url: String
    var prompt: String
    var ifRule: String
    var timeout: Int
    var async: Bool
    var headers: [String: String]
    var allowedEnvVars: [String]
    var pluginRoot: String

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.type = try container.decodeIfPresent(String.self, forKey: .type) ?? ""
        self.command = try container.decodeIfPresent(String.self, forKey: .command) ?? ""
        self.shell = try container.decodeIfPresent(String.self, forKey: .shell) ?? ""
        self.url = try container.decodeIfPresent(String.self, forKey: .url) ?? ""
        self.prompt = try container.decodeIfPresent(String.self, forKey: .prompt) ?? ""
        self.ifRule = try container.decodeIfPresent(String.self, forKey: .ifRule) ?? ""
        self.timeout = try container.decodeIfPresent(Int.self, forKey: .timeout) ?? 0
        self.async = try container.decodeIfPresent(Bool.self, forKey: .async) ?? false
        self.headers = try container.decodeIfPresent([String: String].self, forKey: .headers) ?? [:]
        self.allowedEnvVars = try container.decodeIfPresent([String].self, forKey: .allowedEnvVars) ?? []
        self.pluginRoot = ""
    }

    private enum CodingKeys: String, CodingKey {
        case type, command, shell, url, prompt, timeout, async, headers, allowedEnvVars
        case ifRule = "if"
    }

    func withPluginRoot(_ root: String) -> PluginHookHandler {
        var copy = self
        copy.pluginRoot = root
        return copy
    }

    func timeoutMilliseconds(defaultValue: Int) -> Int {
        timeout > 0 ? timeout * 1000 : defaultValue
    }
}

private enum PluginHookFileLoader {
    static func load(pluginRoots: [URL], maxBytes: Int) throws -> [PluginHookFile] {
        var out: [PluginHookFile] = []
        var seenRoots: Set<String> = []
        for root in pluginRoots {
            let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.path
            guard !rootPath.isEmpty, !seenRoots.contains(rootPath) else { continue }
            seenRoots.insert(rootPath)
            let loaded = try loadOne(root: URL(fileURLWithPath: rootPath), maxBytes: maxBytes)
            out.append(contentsOf: loaded)
        }
        return out
    }

    private static func loadOne(root: URL, maxBytes: Int) throws -> [PluginHookFile] {
        var files: [PluginHookFile] = []
        var refs: [String] = []
        let manifest = root.appendingPathComponent(".claude-plugin/plugin.json")
        if FileManager.default.fileExists(atPath: manifest.path) {
            let manifestResult = try hooksFromManifest(path: manifest, maxBytes: maxBytes)
            files.append(contentsOf: manifestResult.inline)
            refs.append(contentsOf: manifestResult.refs)
        }
        let defaultHook = root.appendingPathComponent("hooks/hooks.json")
        if FileManager.default.fileExists(atPath: defaultHook.path) {
            refs.append("./hooks/hooks.json")
        }
        var seen: Set<String> = []
        for ref in refs {
            let path = try resolve(root: root, ref: ref)
            guard !seen.contains(path.path) else { continue }
            seen.insert(path.path)
            files.append(try readHookFile(path: path, rootPath: root.path, maxBytes: maxBytes))
        }
        return files
    }

    private static func hooksFromManifest(path: URL, maxBytes: Int) throws -> (inline: [PluginHookFile], refs: [String]) {
        let body = try readData(path: path, maxBytes: maxBytes)
        guard let raw = try JSONSerialization.jsonObject(with: body) as? [String: Any], let hooks = raw["hooks"] else {
            return ([], [])
        }
        let data = try JSONSerialization.data(withJSONObject: hooks)
        if hooks is [String: Any] {
            let file = try JSONDecoder().decode(PluginHookFile.self, from: data)
            return ([file], [])
        }
        if let ref = hooks as? String, !ref.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return ([], [ref])
        }
        if let refs = hooks as? [String] {
            return ([], refs)
        }
        throw Failure(code: "invalid_hook_manifest", message: "manifest hooks must be an object, string path, or string path array")
    }

    private static func readHookFile(path: URL, rootPath: String, maxBytes: Int) throws -> PluginHookFile {
        let data = try readData(path: path, maxBytes: maxBytes)
        var file = try JSONDecoder().decode(PluginHookFile.self, from: data)
        file.hooks = file.hooks.mapValues { matchers in
            matchers.map { $0.withPluginRoot(rootPath) }
        }
        return file
    }

    private static func readData(path: URL, maxBytes: Int) throws -> Data {
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: path.path)) != nil {
            throw Failure(code: "hook_file_symlink", message: "hook file must not be a symlink")
        }
        let attrs = try FileManager.default.attributesOfItem(atPath: path.path)
        if let type = attrs[.type] as? FileAttributeType, type != .typeRegular {
            throw Failure(code: "hook_file_not_regular", message: "hook file must be regular")
        }
        let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
        if size > maxBytes {
            throw Failure(code: "hook_file_too_large", message: "hook file exceeded byte limit")
        }
        return try Data(contentsOf: path)
    }

    private static func resolve(root: URL, ref: String) throws -> URL {
        let trimmed = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("./"), !trimmed.contains("\0") else {
            throw Failure(code: "invalid_hook_path", message: "hook path must be a relative ./ path")
        }
        let candidate = root.appendingPathComponent(String(trimmed.dropFirst(2))).standardizedFileURL
        let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.path
        let candidatePath = candidate.resolvingSymlinksInPath().standardizedFileURL.path
        guard candidatePath == rootPath || candidatePath.hasPrefix(rootPath + "/") else {
            throw Failure(code: "hook_path_escape", message: "hook path escapes plugin root")
        }
        return URL(fileURLWithPath: candidatePath)
    }
}

private enum PluginHookMatcherEngine {
    static func handlers(files: [PluginHookFile], event: ToolHookEvent, type: String) -> [PluginHookHandler] {
        var out: [PluginHookHandler] = []
        for file in files {
            for matcher in file.hooks[event.event.rawValue] ?? [] {
                guard matcherMatches(matcher.matcher, toolName: event.toolName) else { continue }
                for handler in matcher.hooks {
                    let handlerType = handler.type.trimmingCharacters(in: .whitespacesAndNewlines)
                    let normalizedType = handlerType.isEmpty ? "command" : handlerType
                    guard normalizedType == type, !handler.async, ifMatches(handler.ifRule, event: event) else { continue }
                    out.append(handler)
                }
            }
        }
        return out
    }

    private static func matcherMatches(_ matcher: String, toolName: String) -> Bool {
        let clean = matcher.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty || clean == "*" { return true }
        let tool = toolName.trimmingCharacters(in: .whitespacesAndNewlines)
        if tool.isEmpty { return false }
        for rawPart in clean.split(separator: "|") {
            let part = rawPart.trimmingCharacters(in: .whitespacesAndNewlines)
            if part == tool { return true }
            if let regex = try? NSRegularExpression(pattern: part), regex.firstMatch(in: tool, range: NSRange(tool.startIndex..., in: tool)) != nil {
                return true
            }
        }
        return false
    }

    private static func ifMatches(_ rule: String, event: ToolHookEvent) -> Bool {
        let clean = rule.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { return true }
        if clean == event.toolName { return true }
        let prefix = event.toolName + "("
        guard clean.hasPrefix(prefix), clean.hasSuffix(")") else { return false }
        let spec = String(clean.dropFirst(prefix.count).dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        return inputMatches(event.toolInputJSON, spec: spec)
    }

    private static func inputMatches(_ inputJSON: String, spec: String) -> Bool {
        let clean = spec.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty || clean == "*" { return true }
        guard let data = inputJSON.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        for key in ["path", "file_path", "glob", "query"] {
            if let value = object[key].map({ String(describing: $0).trimmingCharacters(in: .whitespacesAndNewlines) }), wildcard(value: value, pattern: clean) {
                return true
            }
        }
        return false
    }

    static func wildcard(value: String, pattern: String) -> Bool {
        let pattern = "^" + NSRegularExpression.escapedPattern(for: pattern).replacingOccurrences(of: "\\*", with: ".*") + "$"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        return regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
    }
}

private enum PluginHookPayload {
    static func inputJSON(event: ToolHookEvent, cwd: String, arguments: String) throws -> Data {
        var body: [String: Any] = [
            "session_id": event.runID,
            "cwd": cwd,
            "hook_event_name": event.event.rawValue,
            "tool_name": event.toolName,
            "tool_use_id": "\(event.runID):\(event.event.rawValue):\(event.toolName)",
            "prompt": arguments
        ]
        if let input = jsonObjectOrString(event.toolInputJSON) { body["tool_input"] = input }
        if let output = jsonObjectOrString(event.toolOutputJSON) { body["tool_output"] = output }
        if !event.error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { body["error"] = event.error }
        if event.isInterrupt { body["is_interrupt"] = true }
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    static func modelPrompt(template: String, event: ToolHookEvent, maxBytes: Int) throws -> String {
        let input = try String(decoding: inputJSON(event: event, cwd: "", arguments: ""), as: UTF8.self)
        let clean = template.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = clean.contains("$ARGUMENTS") ? clean.replacingOccurrences(of: "$ARGUMENTS", with: input) : clean + "\n\n" + input
        let bytes = Data(prompt.utf8)
        if bytes.count > maxBytes {
            throw Failure(code: "hook_prompt_too_large", message: "model hook prompt exceeded byte limit")
        }
        return prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func jsonObjectOrString(_ raw: String) -> Any? {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let data = clean.data(using: .utf8) else { return nil }
        if let object = try? JSONSerialization.jsonObject(with: data) { return object }
        return clean
    }
}

private enum PluginHookDecisionParser {
    static func result(event: ToolHookEventName, text: String) -> ToolHookResult {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { return ToolHookResult() }
        guard clean.hasPrefix("{"), let data = clean.data(using: .utf8), let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ToolHookResult(message: clean)
        }
        if let (ok, found) = boolish(body["ok"]), found {
            let reason = stringValue(body["reason"])
            return ok ? ToolHookResult(message: reason) : ToolHookResult(block: true, message: reason)
        }
        if stringValue(body["decision"]).lowercased() == "block" {
            return ToolHookResult(block: true, message: stringValue(body["reason"]))
        }
        if event == .preToolUse,
           let hookSpecific = body["hookSpecificOutput"] as? [String: Any],
           stringValue(hookSpecific["permissionDecision"]).lowercased() == "deny" {
            return ToolHookResult(block: true, message: stringValue(hookSpecific["permissionDecisionReason"]))
        }
        return ToolHookResult()
    }

    private static func boolish(_ value: Any?) -> (Bool, Bool)? {
        if let value = value as? Bool { return (value, true) }
        if let text = value as? String {
            if text.caseInsensitiveCompare("true") == .orderedSame { return (true, true) }
            if text.caseInsensitiveCompare("false") == .orderedSame { return (false, true) }
        }
        return (false, false)
    }

    private static func stringValue(_ value: Any?) -> String {
        guard let value else { return "" }
        return String(describing: value).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private enum PluginHookExecution {
    static func runAsyncHandlers(
        files: [PluginHookFile],
        event: ToolHookEvent,
        type: String,
        execute: (PluginHookHandler) async throws -> ToolHookResult
    ) async throws -> ToolHookResult {
        var message = ""
        for handler in PluginHookMatcherEngine.handlers(files: files, event: event, type: type) {
            let result = try await execute(handler)
            if result.block { return result }
            if message.isEmpty { message = result.message.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        return ToolHookResult(message: message)
    }
}

private struct ShellRunResult: Sendable, Equatable {
    var exitCode: Int
    var stdout: String
    var stderr: String
}

private enum PluginHookShell {
    static func run(command: String, shell: String, taskRoot: URL, stdin: String, timeoutMilliseconds: Int, maxOutputBytes: Int, environment: [String: String]) throws -> ShellRunResult {
        #if os(iOS) || os(tvOS) || os(watchOS)
        return ShellRunResult(exitCode: -1, stdout: "", stderr: "hook shell unavailable on this platform")
        #else
        let executable: String
        let arguments: [String]
        switch shell {
        case "bash":
            executable = "/bin/bash"
            arguments = ["-lc", command]
        case "sh":
            executable = "/bin/sh"
            arguments = ["-lc", command]
        default:
            throw Failure(code: "unsupported_hook_shell", message: "unsupported hook shell \"\(shell)\"")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = taskRoot
        process.environment = environment
        let stdout = Pipe()
        let stderr = Pipe()
        let stdinPipe = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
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
            return ShellRunResult(exitCode: -1, stdout: "", stderr: "hook timed out")
        }
        let stdoutData = stdout.fileHandleForReading.readDataToEndOfFile()
        let stderrData = stderr.fileHandleForReading.readDataToEndOfFile()
        return ShellRunResult(
            exitCode: Int(process.terminationStatus),
            stdout: bounded(stdoutData, maxBytes: maxOutputBytes),
            stderr: bounded(stderrData, maxBytes: maxOutputBytes)
        )
        #endif
    }

    static func environment(config: ToolHookPluginConfig, pluginRoot: String) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["CLAUDE_PROJECT_DIR"] = config.taskRoot.path
        env["CLAUDE_SESSION_ID"] = config.sessionID
        env["CLAUDE_PLUGIN_ROOT"] = pluginRoot
        return env
    }

    static func expand(command: String, pluginRoot: String, config: ToolHookPluginConfig) -> String {
        var out = command
        let quotedRoot = quote(config.taskRoot.path)
        let quotedSession = quote(config.sessionID)
        let quotedPlugin = quote(pluginRoot)
        let replacements = [
            "${CLAUDE_PROJECT_DIR}": quotedRoot,
            "$CLAUDE_PROJECT_DIR": quotedRoot,
            "${CLAUDE_SESSION_ID}": quotedSession,
            "$CLAUDE_SESSION_ID": quotedSession,
            "${CLAUDE_PLUGIN_ROOT}": quotedPlugin,
            "$CLAUDE_PLUGIN_ROOT": quotedPlugin,
            "$ARGUMENTS": quote(config.arguments)
        ]
        for key in replacements.keys.sorted(by: { $0.count > $1.count }) {
            out = out.replacingOccurrences(of: key, with: replacements[key] ?? "''")
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isAllowed(command: String, allow: [String]) -> Bool {
        let clean = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        if allow.contains(where: { $0 == "*" || $0.caseInsensitiveCompare("Bash") == .orderedSame || $0 == clean }) { return true }
        let parts = splitSubcommands(clean)
        guard !parts.isEmpty else { return false }
        for part in parts {
            if !allow.contains(where: { matches(command: part, pattern: $0) }) { return false }
        }
        return true
    }

    private static func matches(command: String, pattern: String) -> Bool {
        let clean = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean == "*" || clean == command { return true }
        if clean.caseInsensitiveCompare("Bash") == .orderedSame { return true }
        if clean.hasPrefix("Bash("), clean.hasSuffix(")") {
            let spec = String(clean.dropFirst(5).dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            if spec == "*" || spec == command { return true }
            if spec.hasSuffix(":*") {
                let prefix = String(spec.dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
                return command == prefix || command.hasPrefix(prefix + " ")
            }
            return PluginHookMatcherEngine.wildcard(value: command, pattern: spec)
        }
        if clean.hasSuffix("*") { return command.hasPrefix(String(clean.dropLast())) }
        return false
    }

    private static func splitSubcommands(_ command: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var inSingle = false
        var inDouble = false
        var escaped = false
        let scalars = Array(command)
        var index = 0
        while index < scalars.count {
            let char = scalars[index]
            if escaped {
                current.append(char)
                escaped = false
            } else if char == "\\" {
                current.append(char)
                escaped = true
            } else if char == "'" && !inDouble {
                current.append(char)
                inSingle.toggle()
            } else if char == "\"" && !inSingle {
                current.append(char)
                inDouble.toggle()
            } else if !inSingle && !inDouble && (char == ";" || char == "\n") {
                flush(&parts, &current)
            } else if !inSingle && !inDouble && index + 1 < scalars.count && ((char == "&" && scalars[index + 1] == "&") || (char == "|" && scalars[index + 1] == "|")) {
                flush(&parts, &current)
                index += 1
            } else {
                current.append(char)
            }
            index += 1
        }
        flush(&parts, &current)
        return parts
    }

    private static func flush(_ parts: inout [String], _ current: inout String) {
        let clean = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty { parts.append(clean) }
        current.removeAll(keepingCapacity: true)
    }

    private static func bounded(_ data: Data, maxBytes: Int) -> String {
        String(decoding: data.prefix(maxBytes), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func quote(_ value: String) -> String {
        if value.isEmpty { return "''" }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

private enum PluginHookEnvironment {
    static func interpolate(_ value: String, allowed: [String]) -> String {
        var out = value
        let env = ProcessInfo.processInfo.environment
        for name in Set(allowed.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }) {
            let replacement = env[name] ?? ""
            out = out.replacingOccurrences(of: "${\(name)}", with: replacement)
            out = out.replacingOccurrences(of: "$\(name)", with: replacement)
        }
        return out
    }
}

private extension ToolHookEvent {
    func withEvent(_ value: ToolHookEventName) -> ToolHookEvent {
        var copy = self
        copy.event = value
        return copy
    }
}
