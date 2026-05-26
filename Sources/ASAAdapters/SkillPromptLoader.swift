import Foundation
import ASACore

public enum SkillKind: String, Codable, Sendable, Equatable {
    case directory
    case commandFile = "command-file"
}

public struct SkillPluginRoot: Codable, Sendable, Equatable {
    public var name: String
    public var root: URL?
    public var skillRoot: URL
    public var commandRoot: URL?

    public init(name: String, skillRoot: URL, commandRoot: URL? = nil, root: URL? = nil) {
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.root = root
        self.skillRoot = skillRoot
        self.commandRoot = commandRoot
    }
}

public struct SkillLoadConfig: Sendable, Equatable {
    public var skillRoot: URL
    public var commandRoot: URL?
    public var selectedNames: [String]
    public var arguments: String
    public var sessionID: String
    public var maxBytes: Int
    public var maxRenderedBytes: Int
    public var maxSkillLines: Int
    public var pluginRoots: [SkillPluginRoot]
    public var allowDynamicContext: Bool

    public init(
        skillRoot: URL,
        commandRoot: URL? = nil,
        selectedNames: [String],
        arguments: String = "",
        sessionID: String = "",
        maxBytes: Int = 64 * 1024,
        maxRenderedBytes: Int = 24 * 1024,
        maxSkillLines: Int = 500,
        pluginRoots: [SkillPluginRoot] = [],
        allowDynamicContext: Bool = false
    ) {
        self.skillRoot = skillRoot
        self.commandRoot = commandRoot
        self.selectedNames = selectedNames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        self.arguments = arguments
        self.sessionID = sessionID
        self.maxBytes = max(1, maxBytes)
        self.maxRenderedBytes = max(1, maxRenderedBytes)
        self.maxSkillLines = max(1, maxSkillLines)
        self.pluginRoots = pluginRoots
        self.allowDynamicContext = allowDynamicContext
    }
}

public struct SkillPromptBlock: Codable, Sendable, Equatable {
    public var name: String
    public var localName: String
    public var pluginName: String
    public var pluginRoot: String
    public var kind: SkillKind
    public var sourcePath: String
    public var rendered: String
    public var compacted: Bool

    public init(
        name: String,
        localName: String,
        pluginName: String = "",
        pluginRoot: String = "",
        kind: SkillKind,
        sourcePath: String,
        rendered: String,
        compacted: Bool = false
    ) {
        self.name = name
        self.localName = localName
        self.pluginName = pluginName
        self.pluginRoot = pluginRoot
        self.kind = kind
        self.sourcePath = sourcePath
        self.rendered = rendered
        self.compacted = compacted
    }

    private enum CodingKeys: String, CodingKey {
        case name
        case localName = "local_name"
        case pluginName = "plugin_name"
        case pluginRoot = "plugin_root"
        case kind
        case sourcePath = "source_path"
        case rendered
        case compacted
    }
}

public struct SkillPromptLoader: Sendable {
    private let markdownParser = SkillMarkdownParser()

    public init() {}

    public func loadSelected(_ config: SkillLoadConfig) throws -> [SkillPromptBlock] {
        let pluginSpecs = try SkillInventory.pluginSpecs(config.pluginRoots, maxBytes: config.maxBytes)
        var output: [SkillPromptBlock] = []
        var seen: Set<String> = []
        for rawName in config.selectedNames {
            let selector = try SkillSelector(rawName)
            let block = try load(selector: selector, config: config, pluginSpecs: pluginSpecs)
            if seen.contains(block.name) {
                throw Failure(code: "duplicate_skill", message: "duplicate skill \"\(block.name)\"")
            }
            seen.insert(block.name)
            output.append(block)
        }
        return output
    }

    private func load(selector: SkillSelector, config: SkillLoadConfig, pluginSpecs: [String: PluginSpec]) throws -> SkillPromptBlock {
        if let plugin = selector.plugin {
            guard let spec = pluginSpecs[plugin] else {
                throw Failure(code: "skill_not_found", message: "plugin skill root \"\(plugin)\" not found")
            }
            return try loadPlugin(selector: selector, spec: spec, config: config)
        }
        return try loadFromRoots(selector: selector, skillRoot: config.skillRoot, commandRoot: config.commandRoot, config: config)
    }

    private func loadFromRoots(selector: SkillSelector, skillRoot: URL, commandRoot: URL?, config: SkillLoadConfig) throws -> SkillPromptBlock {
        let displayName = selector.displayName
        let directory = skillRoot.appendingPathComponent(selector.localName, isDirectory: true)
        let skillFile = directory.appendingPathComponent("SKILL.md")
        if regularFileExists(skillFile) {
            return try loadMarkdown(
                path: skillFile,
                displayName: displayName,
                localName: selector.localName,
                kind: .directory,
                requireFrontmatter: true,
                config: config,
                pluginName: "",
                pluginRoot: ""
            )
        }
        if let commandRoot {
            let commandFile = commandRoot.appendingPathComponent(selector.localName + ".md")
            if regularFileExists(commandFile) {
                return try loadMarkdown(
                    path: commandFile,
                    displayName: displayName,
                    localName: selector.localName,
                    kind: .commandFile,
                    requireFrontmatter: false,
                    config: config,
                    pluginName: "",
                    pluginRoot: ""
                )
            }
        }
        throw Failure(code: "skill_not_found", message: "skill \"\(displayName)\" not found")
    }

    private func loadPlugin(selector: SkillSelector, spec: PluginSpec, config: SkillLoadConfig) throws -> SkillPromptBlock {
        for root in spec.skillRoots {
            let direct = root.appendingPathComponent("SKILL.md")
            if regularFileExists(direct) {
                let raw = try SkillInventory.readRegularUTF8File(direct, maxBytes: config.maxBytes)
                let parsed = try markdownParser.parse(raw, requireFrontmatter: true)
                let frontName = parsed.metadata["name", default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
                if frontName == selector.localName {
                    return try loadMarkdown(
                        path: direct,
                        displayName: selector.displayName,
                        localName: selector.localName,
                        kind: .directory,
                        requireFrontmatter: true,
                        config: config,
                        pluginName: spec.name,
                        pluginRoot: spec.root.path
                    )
                }
            }
            let directory = root.appendingPathComponent(selector.localName, isDirectory: true)
            let skillFile = directory.appendingPathComponent("SKILL.md")
            if regularFileExists(skillFile) {
                return try loadMarkdown(
                    path: skillFile,
                    displayName: selector.displayName,
                    localName: selector.localName,
                    kind: .directory,
                    requireFrontmatter: true,
                    config: config,
                    pluginName: spec.name,
                    pluginRoot: spec.root.path
                )
            }
        }
        for root in spec.commandRoots {
            if regularFileExists(root), root.pathExtension == "md", root.deletingPathExtension().lastPathComponent == selector.localName {
                return try loadMarkdown(
                    path: root,
                    displayName: selector.displayName,
                    localName: selector.localName,
                    kind: .commandFile,
                    requireFrontmatter: false,
                    config: config,
                    pluginName: spec.name,
                    pluginRoot: spec.root.path
                )
            }
            let commandFile = root.appendingPathComponent(selector.localName + ".md")
            if regularFileExists(commandFile) {
                return try loadMarkdown(
                    path: commandFile,
                    displayName: selector.displayName,
                    localName: selector.localName,
                    kind: .commandFile,
                    requireFrontmatter: false,
                    config: config,
                    pluginName: spec.name,
                    pluginRoot: spec.root.path
                )
            }
        }
        throw Failure(code: "skill_not_found", message: "skill \"\(selector.displayName)\" not found")
    }

    private func loadMarkdown(
        path: URL,
        displayName: String,
        localName: String,
        kind: SkillKind,
        requireFrontmatter: Bool,
        config: SkillLoadConfig,
        pluginName: String,
        pluginRoot: String
    ) throws -> SkillPromptBlock {
        let raw = try SkillInventory.readRegularUTF8File(path, maxBytes: config.maxBytes)
        let parsed = try markdownParser.parse(raw, requireFrontmatter: requireFrontmatter)
        let frontName = parsed.metadata["name", default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
        if !frontName.isEmpty && !isValidSkillName(frontName) {
            throw Failure(code: "invalid_skill_name", message: "frontmatter.name \"\(frontName)\" is invalid")
        }
        let body = parsed.body.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.isEmpty {
            throw Failure(code: "invalid_skill", message: "skill body is empty")
        }
        if !config.allowDynamicContext {
            try rejectUnsupportedDynamicContext(in: body)
        }
        let skillDirectory = path.deletingLastPathComponent().path
        let expanded = try expandSkillContent(
            body,
            metadata: parsed,
            arguments: config.arguments,
            sessionID: config.sessionID,
            skillDirectory: skillDirectory,
            pluginRoot: pluginRoot
        )
        let rendered = render(
            name: displayName,
            kind: kind,
            path: path,
            metadata: parsed,
            body: expanded,
            references: loadReferences(skillDirectory: skillDirectory, maxBytes: config.maxBytes)
        )
        let compacted = compact(rendered, maxRenderedBytes: config.maxRenderedBytes, maxSkillLines: config.maxSkillLines)
        return SkillPromptBlock(
            name: displayName,
            localName: localName,
            pluginName: pluginName,
            pluginRoot: pluginRoot,
            kind: kind,
            sourcePath: path.path,
            rendered: compacted.text,
            compacted: compacted.compacted
        )
    }

    private func render(name: String, kind: SkillKind, path: URL, metadata: ParsedSkillMarkdown, body: String, references: [SkillReference]) -> String {
        var lines = ["# Skill: \(name)", "kind: \(kind.rawValue)", "source: \(path.path)"]
        let keys = Set(metadata.metadata.keys).union(metadata.listMetadata.keys).sorted()
        for key in keys where !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let values = metadata.listMetadata[key], !values.isEmpty {
                lines.append("\(key): \(values.joined(separator: " "))")
                continue
            }
            let value = metadata.metadata[key, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { lines.append("\(key): \(value)") }
        }
        if !references.isEmpty {
            lines.append("execution_behavior: prompt_context_only")
            lines.append("dynamic_behavior: metadata_only")
            lines.append("bundled_references: \(references.map(\.relativePath).joined(separator: " "))")
            let inline = references.filter(\.inline)
            if !inline.isEmpty {
                lines.append("")
                lines.append("Inline reference resources:")
                for reference in inline {
                    lines.append("--- \(reference.relativePath) ---")
                    lines.append(reference.content)
                }
            }
        }
        lines.append("")
        lines.append(body)
        return lines.joined(separator: "\n")
    }

    private func rejectUnsupportedDynamicContext(in body: String) throws {
        if Regex(pattern: #"!`[^`]+`"#).contains(body) || Regex(pattern: #"(?m)^```!\s*$"#).contains(body) || Regex(pattern: #"(?m)^````!\s*$"#).contains(body) {
            throw Failure(code: "skill_dynamic_context_not_supported", message: "dynamic skill shell context is not executed by ASA")
        }
    }

    private func expandSkillContent(
        _ body: String,
        metadata: ParsedSkillMarkdown,
        arguments: String,
        sessionID: String,
        skillDirectory: String,
        pluginRoot: String
    ) throws -> String {
        let args = try splitShellArguments(arguments)
        let named = namedArguments(metadata: metadata, args: args)
        var output = body
        let hadArgumentPlaceholder = containsArgumentPlaceholder(output, namedKeys: Array(named.keys))
        output = output.replacingOccurrences(of: "${CLAUDE_SESSION_ID}", with: sessionID)
        output = output.replacingOccurrences(of: "${CLAUDE_SKILL_DIR}", with: skillDirectory)
        output = output.replacingOccurrences(of: "${CLAUDE_PLUGIN_ROOT}", with: pluginRoot)
        output = replaceIndexedArguments(in: output, args: args)
        output = replacePositionalArguments(in: output, args: args)
        for key in named.keys.sorted(by: { $0.count > $1.count }) {
            output = replaceToken("$" + key, in: output, with: named[key, default: ""])
        }
        output = output.replacingOccurrences(of: "$ARGUMENTS", with: arguments)
        if !arguments.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !hadArgumentPlaceholder {
            output += "\n\nARGUMENTS: \(arguments)"
        }
        return output
    }

    private func loadReferences(skillDirectory: String, maxBytes: Int) -> [SkillReference] {
        let root = URL(fileURLWithPath: skillDirectory).appendingPathComponent("references", isDirectory: true)
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey], options: [.skipsHiddenFiles])
        var output: [SkillReference] = []
        var remaining = maxBytes
        let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.path
        while let url = enumerator?.nextObject() as? URL {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values?.isRegularFile == true, values?.isSymbolicLink != true else { continue }
            let canonical = url.resolvingSymlinksInPath().standardizedFileURL.path
            let relativeSuffix = canonical.hasPrefix(rootPath + "/") ? String(canonical.dropFirst(rootPath.count + 1)) : url.lastPathComponent
            let relativePath = "references/" + relativeSuffix
            let size = values?.fileSize ?? 0
            if size <= 0 || size > maxBytes { continue }
            guard let data = try? Data(contentsOf: url), let content = String(data: data, encoding: .utf8) else {
                output.append(SkillReference(relativePath: relativePath, content: "", inline: false))
                continue
            }
            let inline = size <= remaining
            if inline { remaining -= size }
            output.append(SkillReference(relativePath: relativePath, content: inline ? content.trimmingCharacters(in: .whitespacesAndNewlines) : "", inline: inline))
        }
        return output.sorted { $0.relativePath < $1.relativePath }
    }

    private func containsArgumentPlaceholder(_ text: String, namedKeys: [String]) -> Bool {
        if text.contains("$ARGUMENTS") { return true }
        if Regex(pattern: #"\$[0-9]+"#).contains(text) { return true }
        for key in namedKeys where Regex(pattern: #"(^|[^A-Za-z0-9_-])\$"# + NSRegularExpression.escapedPattern(for: key) + #"([^A-Za-z0-9_-]|$)"#).contains(text) {
            return true
        }
        return false
    }

    private func namedArguments(metadata: ParsedSkillMarkdown, args: [String]) -> [String: String] {
        let names = compactStrings(metadata.listMetadata["arguments"] ?? metadata.metadata["arguments", default: ""].split(separator: " ").map(String.init))
            .filter { isValidArgumentName($0) }
        var output: [String: String] = [:]
        for (index, name) in names.enumerated() where index < args.count {
            output[name] = args[index]
        }
        return output
    }

    private func replaceIndexedArguments(in text: String, args: [String]) -> String {
        replaceMatches(pattern: #"\$ARGUMENTS\[([0-9]+)\]"#, in: text) { match, source in
            guard match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: source), let index = Int(source[range]), args.indices.contains(index) else {
                return ""
            }
            return args[index]
        }
    }

    private func replacePositionalArguments(in text: String, args: [String]) -> String {
        replaceMatches(pattern: #"\$([0-9]+)"#, in: text) { match, source in
            guard match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: source), let index = Int(source[range]), args.indices.contains(index) else {
                return ""
            }
            return args[index]
        }
    }

    private func replaceToken(_ token: String, in text: String, with replacement: String) -> String {
        let pattern = #"(^|[^A-Za-z0-9_-])"# + NSRegularExpression.escapedPattern(for: token) + #"([^A-Za-z0-9_-]|$)"#
        return replaceMatches(pattern: pattern, in: text) { match, source in
            let prefix = Range(match.range(at: 1), in: source).map { String(source[$0]) } ?? ""
            let suffix = Range(match.range(at: 2), in: source).map { String(source[$0]) } ?? ""
            return prefix + replacement + suffix
        }
    }

    private func replaceMatches(pattern: String, in text: String, transform: (NSTextCheckingResult, String) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        var output = text
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text))
        for match in matches.reversed() {
            guard let range = Range(match.range, in: output) else { continue }
            output.replaceSubrange(range, with: transform(match, text))
        }
        return output
    }

    private func splitShellArguments(_ raw: String) throws -> [String] {
        var output: [String] = []
        var current = ""
        var quote: Character?
        var escaped = false
        var tokenStarted = false
        for character in raw {
            if escaped {
                current.append(character)
                escaped = false
                tokenStarted = true
                continue
            }
            if character == "\\" && quote != "'" {
                escaped = true
                tokenStarted = true
                continue
            }
            if let activeQuote = quote {
                if character == activeQuote {
                    quote = nil
                } else {
                    current.append(character)
                }
                tokenStarted = true
                continue
            }
            if character == "'" || character == "\"" {
                quote = character
                tokenStarted = true
                continue
            }
            if character.isWhitespace {
                if tokenStarted {
                    output.append(current)
                    current = ""
                    tokenStarted = false
                }
                continue
            }
            current.append(character)
            tokenStarted = true
        }
        if escaped { current.append("\\") }
        if quote != nil {
            throw Failure(code: "invalid_skill_arguments", message: "unterminated quoted skill argument")
        }
        if tokenStarted { output.append(current) }
        return output
    }

    private func compact(_ value: String, maxRenderedBytes: Int, maxSkillLines: Int) -> (text: String, compacted: Bool) {
        var text = value
        var wasCompacted = false
        let lines = text.components(separatedBy: "\n")
        if lines.count > maxSkillLines {
            text = lines.prefix(maxSkillLines).joined(separator: "\n") + "\n[skill truncated: line budget exceeded]"
            wasCompacted = true
        }
        let data = Data(text.utf8)
        if data.count > maxRenderedBytes {
            text = String(decoding: data.prefix(maxRenderedBytes), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                + "\n[skill truncated: byte budget exceeded]"
            wasCompacted = true
        }
        return (text, wasCompacted)
    }

    private func regularFileExists(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])).map { $0.isRegularFile == true && $0.isSymbolicLink != true } ?? false
    }

    private func isValidSkillName(_ name: String) -> Bool {
        SkillSelector.isValidStandardName(name)
    }

    private func isValidArgumentName(_ name: String) -> Bool {
        let regex = try? NSRegularExpression(pattern: #"^[A-Za-z_][A-Za-z0-9_-]{0,63}$"#)
        guard let regex else { return false }
        return regex.firstMatch(in: name, range: NSRange(name.startIndex..<name.endIndex, in: name)) != nil
    }

    private func compactStrings(_ values: [String]) -> [String] {
        values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}

private struct Regex: Sendable {
    let regex: NSRegularExpression?

    init(pattern: String) {
        self.regex = try? NSRegularExpression(pattern: pattern)
    }

    func contains(_ text: String) -> Bool {
        guard let regex else { return false }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)) != nil
    }
}

private struct SkillReference: Sendable, Equatable {
    var relativePath: String
    var content: String
    var inline: Bool
}
