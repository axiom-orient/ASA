import Foundation
import ASACore

public struct SkillManifest: Codable, Sendable, Equatable {
    public var name: String
    public var skills: [String]
    public var commands: [String]
    public var hooks: [String]

    public init(name: String = "", skills: [String] = [], commands: [String] = [], hooks: [String] = []) {
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.skills = skills.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        self.commands = commands.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        self.hooks = hooks.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}

public struct PluginSpec: Sendable, Equatable {
    public var name: String
    public var root: URL
    public var skillRoots: [URL]
    public var commandRoots: [URL]
    public var hookRoots: [URL]
    public var manifest: SkillManifest

    public init(
        name: String,
        root: URL,
        skillRoots: [URL],
        commandRoots: [URL],
        hookRoots: [URL] = [],
        manifest: SkillManifest = SkillManifest()
    ) {
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.root = root
        self.skillRoots = skillRoots
        self.commandRoots = commandRoots
        self.hookRoots = hookRoots
        self.manifest = manifest
    }
}

public struct SkillInfo: Codable, Sendable, Equatable {
    public var name: String
    public var localName: String
    public var pluginName: String
    public var kind: SkillKind
    public var sourcePath: String
    public var description: String

    public init(
        name: String,
        localName: String,
        pluginName: String = "",
        kind: SkillKind,
        sourcePath: String,
        description: String = ""
    ) {
        self.name = name
        self.localName = localName
        self.pluginName = pluginName
        self.kind = kind
        self.sourcePath = sourcePath
        self.description = description
    }
}

public struct SkillInventoryConfig: Sendable, Equatable {
    public var skillRoot: URL
    public var commandRoot: URL?
    public var pluginRoots: [SkillPluginRoot]
    public var maxBytes: Int

    public init(skillRoot: URL, commandRoot: URL? = nil, pluginRoots: [SkillPluginRoot] = [], maxBytes: Int = 64 * 1024) {
        self.skillRoot = skillRoot
        self.commandRoot = commandRoot
        self.pluginRoots = pluginRoots
        self.maxBytes = max(1, maxBytes)
    }
}

public enum SkillInventory {
    public static func extractDirectInvocationArgs(_ args: [String]) throws -> (selector: String?, remaining: [String]) {
        guard let first = args.first else { return (nil, []) }
        let trimmed = first.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") || trimmed.hasPrefix("$") else { return (nil, args) }
        let selector = try SkillSelector(trimmed)
        return (selector.displayName, Array(args.dropFirst()))
    }

    public static func listAvailable(_ config: SkillInventoryConfig) throws -> [SkillInfo] {
        var output: [SkillInfo] = []
        output.append(contentsOf: try listDirectorySkills(root: config.skillRoot, pluginName: "", maxBytes: config.maxBytes))
        if let commandRoot = config.commandRoot {
            output.append(contentsOf: try listCommandFiles(root: commandRoot, pluginName: "", maxBytes: config.maxBytes))
        }
        let specs = try pluginSpecs(config.pluginRoots, maxBytes: config.maxBytes)
        for spec in specs.values.sorted(by: { $0.name < $1.name }) {
            for root in spec.skillRoots {
                output.append(contentsOf: try listDirectorySkills(root: root, pluginName: spec.name, maxBytes: config.maxBytes))
            }
            for root in spec.commandRoots {
                output.append(contentsOf: try listCommandFiles(root: root, pluginName: spec.name, maxBytes: config.maxBytes))
            }
        }
        return dedupeByName(output).sorted(by: { $0.name < $1.name })
    }

    static func pluginSpecs(_ roots: [SkillPluginRoot], maxBytes: Int) throws -> [String: PluginSpec] {
        var output: [String: PluginSpec] = [:]
        for root in roots {
            let spec = try buildPluginSpec(root, maxBytes: maxBytes)
            if output[spec.name] != nil {
                throw Failure(code: "duplicate_skill_plugin", message: "duplicate skill plugin mapping \"\(spec.name)\"")
            }
            output[spec.name] = spec
        }
        return output
    }

    static func buildPluginSpec(_ root: SkillPluginRoot, maxBytes: Int) throws -> PluginSpec {
        let pluginRoot = try canonicalPluginRoot(root)
        let parsed = try readManifest(root: pluginRoot, maxBytes: maxBytes)
        let name = try resolvedPluginName(root: root, manifest: parsed.manifest, pluginRoot: pluginRoot)
        let skillRoots = try resolveComponentRoots(
            pluginRoot: pluginRoot,
            refs: parsed.manifest.skills.isEmpty ? ["./skills"] : parsed.manifest.skills,
            defaultDirectory: root.skillRoot,
            requireDotSlash: !parsed.manifest.skills.isEmpty
        )
        let commandRoots = try resolveComponentRoots(
            pluginRoot: pluginRoot,
            refs: parsed.manifest.commands.isEmpty ? ["./commands"] : parsed.manifest.commands,
            defaultDirectory: root.commandRoot,
            requireDotSlash: !parsed.manifest.commands.isEmpty
        )
        let hookRoots = try resolveComponentRoots(
            pluginRoot: pluginRoot,
            refs: parsed.manifest.hooks.isEmpty ? ["./hooks"] : parsed.manifest.hooks,
            defaultDirectory: pluginRoot.appendingPathComponent("hooks", isDirectory: true),
            requireDotSlash: !parsed.manifest.hooks.isEmpty,
            allowMissing: true
        )
        return PluginSpec(name: name, root: pluginRoot, skillRoots: skillRoots, commandRoots: commandRoots, hookRoots: hookRoots, manifest: parsed.manifest)
    }

    private static func canonicalPluginRoot(_ root: SkillPluginRoot) throws -> URL {
        let base = (root.root ?? root.skillRoot.deletingLastPathComponent()).standardizedFileURL
        let values = try base.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        if values.isSymbolicLink == true || values.isDirectory != true {
            throw Failure(code: "invalid_skill_plugin_root", message: "plugin root must be a regular directory")
        }
        return base.resolvingSymlinksInPath().standardizedFileURL
    }

    private static func resolvedPluginName(root: SkillPluginRoot, manifest: SkillManifest, pluginRoot: URL) throws -> String {
        let requested = root.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let manifestName = manifest.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !requested.isEmpty && !manifestName.isEmpty && requested != manifestName {
            throw Failure(code: "invalid_skill_plugin_name", message: "plugin mapping name \"\(requested)\" does not match manifest name \"\(manifestName)\"")
        }
        let name = manifestName.isEmpty ? (requested.isEmpty ? pluginRoot.lastPathComponent : requested) : manifestName
        guard SkillSelector.isValidStandardName(name) else {
            throw Failure(code: "invalid_skill_plugin_name", message: "invalid plugin name \"\(name)\"")
        }
        return name
    }

    private static func readManifest(root: URL, maxBytes: Int) throws -> (path: URL?, manifest: SkillManifest) {
        let candidates = [
            root.appendingPathComponent(".claude-plugin/plugin.json"),
            root.appendingPathComponent("plugin.json")
        ]
        for path in candidates {
            guard FileManager.default.fileExists(atPath: path.path) else { continue }
            let body = try readRegularData(path, maxBytes: maxBytes)
            guard let object = try JSONSerialization.jsonObject(with: body) as? [String: Any] else {
                throw Failure(code: "invalid_skill_plugin_manifest", message: "plugin manifest must be a json object")
            }
            return (path, SkillManifest(
                name: stringField(object["name"]),
                skills: try stringListField(object["skills"], field: "skills"),
                commands: try stringListField(object["commands"], field: "commands"),
                hooks: try stringListField(object["hooks"], field: "hooks")
            ))
        }
        return (nil, SkillManifest())
    }

    private static func resolveComponentRoots(
        pluginRoot: URL,
        refs: [String],
        defaultDirectory: URL?,
        requireDotSlash: Bool,
        allowMissing: Bool = false
    ) throws -> [URL] {
        if refs.isEmpty {
            guard let defaultDirectory else { return [] }
            return [defaultDirectory.resolvingSymlinksInPath().standardizedFileURL]
        }
        var output: [URL] = []
        var seen: Set<String> = []
        for ref in refs {
            let trimmed = ref.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            let resolved: URL
            if requireDotSlash {
                guard trimmed.hasPrefix("./") else {
                    throw Failure(code: "invalid_skill_plugin_path", message: "custom plugin paths must start with ./")
                }
                resolved = try resolveRelativePath(root: pluginRoot, ref: trimmed)
            } else if trimmed.hasPrefix("./") {
                resolved = try resolveRelativePath(root: pluginRoot, ref: trimmed)
            } else if let defaultDirectory, trimmed == defaultDirectory.lastPathComponent {
                resolved = defaultDirectory
            } else {
                resolved = pluginRoot.appendingPathComponent(trimmed)
            }
            let canonical = resolved.resolvingSymlinksInPath().standardizedFileURL
            if !allowMissing && !FileManager.default.fileExists(atPath: canonical.path) {
                continue
            }
            if seen.insert(canonical.path).inserted {
                output.append(canonical)
            }
        }
        return output
    }

    private static func resolveRelativePath(root: URL, ref: String) throws -> URL {
        let candidate = root.appendingPathComponent(String(ref.dropFirst(2))).standardizedFileURL
        let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.path
        let candidatePath = candidate.resolvingSymlinksInPath().standardizedFileURL.path
        guard candidatePath == rootPath || candidatePath.hasPrefix(rootPath + "/") else {
            throw Failure(code: "skill_plugin_path_escape", message: "plugin path escapes plugin root")
        }
        return URL(fileURLWithPath: candidatePath)
    }

    private static func listDirectorySkills(root: URL, pluginName: String, maxBytes: Int) throws -> [SkillInfo] {
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        var output: [SkillInfo] = []
        for url in try recursiveRegularFiles(root: root) where url.lastPathComponent == "SKILL.md" {
            let raw = try readRegularUTF8File(url, maxBytes: maxBytes)
            let parsed = try SkillMarkdownParser(allowEmptyKeys: true).parse(raw, requireFrontmatter: true)
            let directoryName = url.deletingLastPathComponent().lastPathComponent
            let localName = pluginName.isEmpty ? directoryName : resolvedPluginSkillLocalName(directoryName: directoryName, metadataName: parsed.metadata["name", default: ""])
            guard SkillSelector.isValidStandardName(localName) else { continue }
            let fullName = pluginName.isEmpty ? localName : pluginName + ":" + localName
            output.append(SkillInfo(
                name: fullName,
                localName: localName,
                pluginName: pluginName,
                kind: .directory,
                sourcePath: url.path,
                description: skillDescription(metadata: parsed)
            ))
        }
        return output
    }

    private static func listCommandFiles(root: URL, pluginName: String, maxBytes: Int) throws -> [SkillInfo] {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory) else { return [] }
        if !isDirectory.boolValue {
            guard root.pathExtension == "md" else { return [] }
            return [try commandInfo(url: root, pluginName: pluginName, maxBytes: maxBytes)]
        }
        var output: [SkillInfo] = []
        for url in try recursiveRegularFiles(root: root) where url.pathExtension == "md" {
            output.append(try commandInfo(url: url, pluginName: pluginName, maxBytes: maxBytes))
        }
        return output
    }

    private static func recursiveRegularFiles(root: URL) throws -> [URL] {
        var output: [URL] = []
        var stack = [root.resolvingSymlinksInPath().standardizedFileURL]
        var visited: Set<String> = []
        while let directory = stack.popLast() {
            let canonicalDirectory = directory.resolvingSymlinksInPath().standardizedFileURL
            guard visited.insert(canonicalDirectory.path).inserted else { continue }
            let children = try FileManager.default.contentsOfDirectory(
                at: canonicalDirectory,
                includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            )
            for child in children {
                let values = try child.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
                guard values.isSymbolicLink != true else { continue }
                if values.isDirectory == true {
                    stack.append(child)
                } else if values.isRegularFile == true {
                    output.append(child)
                }
            }
        }
        return output.sorted(by: { $0.path < $1.path })
    }

    private static func commandInfo(url: URL, pluginName: String, maxBytes: Int) throws -> SkillInfo {
        let raw = try readRegularUTF8File(url, maxBytes: maxBytes)
        let parsed = try SkillMarkdownParser(allowEmptyKeys: true).parse(raw, requireFrontmatter: false)
        let localName = url.deletingPathExtension().lastPathComponent
        let fullName = pluginName.isEmpty ? localName : pluginName + ":" + localName
        return SkillInfo(
            name: fullName,
            localName: localName,
            pluginName: pluginName,
            kind: .commandFile,
            sourcePath: url.path,
            description: skillDescription(metadata: parsed)
        )
    }

    private static func resolvedPluginSkillLocalName(directoryName: String, metadataName: String) -> String {
        let trimmedMetadata = metadataName.trimmingCharacters(in: .whitespacesAndNewlines)
        if SkillSelector.isValidStandardName(directoryName) {
            return directoryName
        }
        return trimmedMetadata
    }

    private static func skillDescription(metadata: ParsedSkillMarkdown) -> String {
        let direct = metadata.metadata["description", default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
        if !direct.isEmpty { return direct }
        for line in metadata.body.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return ""
    }

    private static func stringField(_ value: Any?) -> String {
        guard let value else { return "" }
        return String(describing: value).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stringListField(_ value: Any?, field: String) throws -> [String] {
        guard let value else { return [] }
        if let string = value as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? [] : [trimmed]
        }
        if let strings = value as? [String] {
            return strings.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        if value is [String: Any] {
            return []
        }
        throw Failure(code: "invalid_skill_plugin_manifest", message: "manifest \(field) must be a string or string array")
    }

    private static func dedupeByName(_ values: [SkillInfo]) -> [SkillInfo] {
        var output: [SkillInfo] = []
        var seen: Set<String> = []
        for item in values {
            if seen.insert(item.name).inserted {
                output.append(item)
            }
        }
        return output
    }

    static func readRegularUTF8File(_ url: URL, maxBytes: Int) throws -> String {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        if values.isSymbolicLink == true || values.isRegularFile != true {
            throw Failure(code: "invalid_skill_file", message: "skill source must be a regular file")
        }
        if let size = values.fileSize, size > maxBytes {
            throw Failure(code: "skill_too_large", message: "skill exceeds byte limit")
        }
        let data = try Data(contentsOf: url)
        guard let text = String(data: data, encoding: .utf8) else {
            throw Failure(code: "non_utf8_skill", message: "skill is not utf-8")
        }
        return text
    }

    private static func readRegularData(_ url: URL, maxBytes: Int) throws -> Data {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        if values.isSymbolicLink == true || values.isRegularFile != true {
            throw Failure(code: "invalid_skill_file", message: "plugin manifest must be a regular file")
        }
        if let size = values.fileSize, size > maxBytes {
            throw Failure(code: "skill_too_large", message: "plugin manifest exceeds byte limit")
        }
        return try Data(contentsOf: url)
    }
}
