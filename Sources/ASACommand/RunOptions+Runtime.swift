import Foundation
import ASACore
import ASARuntime
import ASAApplication
import ASAAdapters
import ASALocalAdapters

extension RunOptions {
    func run() async throws -> CoreResult {
        let clock = SystemTaskClock()
        let journal = JSONLTaskJournalStore(root: journalRoot, clock: clock)
        let effects = JSONTaskEffectStore(root: effectRoot, clock: clock)
        let taskRoot = taskRoot.path
        let file = try LocalFilePort(taskRoot: taskRoot)
        let evidence = try LocalEvidencePort(taskRoot: taskRoot)
        let model = try makeModelPort()
        let web: any TaskWebPort = webEnabled
            ? HTTPWebPort(config: HTTPWebPortConfig(
                searchEndpoint: searchEndpoint,
                maxBytes: webMaxBytes,
                maxSearchLimit: webSearchLimit,
                timeoutMilliseconds: webTimeoutMilliseconds
            ))
            : DisabledWebPort()
        let skillBlocks = try loadSkillBlocks(sessionID: runID)
        let toolHooks = try makeToolHooks(model: model)
        let service = CoreService(config: CoreServiceConfig(
            journal: journal,
            effects: effects,
            identifiers: SequentialTaskIdentifier(runPrefix: "run", effectPrefix: "effect"),
            interpreter: TaskCommandInterpreter(ports: TaskCommandPorts(
                model: model,
                file: file,
                evidence: evidence,
                web: web
            )),
            toolHooks: toolHooks
        ))
        return try await service.run(CoreRequest(
            runID: runID,
            text: text,
            taskRoot: taskRoot,
            skillBlocks: skillBlocks
        ))
    }

    func loadSkillBlocks(sessionID: String) throws -> [String] {
        if skills.isEmpty { return [] }
        let blocks = try SkillPromptLoader().loadSelected(SkillLoadConfig(
            skillRoot: resolvedSkillRoot,
            commandRoot: resolvedCommandRoot,
            selectedNames: skills,
            arguments: skillArguments ?? text,
            sessionID: sessionID,
            maxBytes: skillMaxBytes,
            maxRenderedBytes: skillMaxRenderedBytes,
            maxSkillLines: skillMaxLines,
            pluginRoots: skillPluginRoots,
            allowDynamicContext: enableShellHooks
        ))
        let shell = try ShellSkillExtension.apply(
            blocks: blocks,
            config: ShellSkillExtensionConfig(
                enabled: enableShellHooks,
                taskRoot: taskRoot,
                sessionID: sessionID,
                arguments: skillArguments ?? text,
                allowCommands: hookShellAllow,
                timeoutMilliseconds: hookTimeoutMilliseconds,
                maxOutputBytes: hookMaxOutputBytes,
                pluginRoots: skillPluginBaseRoots
            )
        )
        var rendered = shell.blocks.map(\.rendered)
        if !shell.contextText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rendered.append(shell.contextText)
        }
        return rendered
    }

    func skillListText() throws -> String {
        let infos = try SkillInventory.listAvailable(SkillInventoryConfig(
            skillRoot: resolvedSkillRoot,
            commandRoot: resolvedCommandRoot,
            pluginRoots: skillPluginRoots,
            maxBytes: skillMaxBytes
        ))
        if infos.isEmpty {
            return "(no skills found)"
        }
        return infos.map { info in
            let description = info.description.trimmingCharacters(in: .whitespacesAndNewlines)
            return description.isEmpty ? info.name : "\(info.name)\t\(description)"
        }.joined(separator: "\n")
    }

    func makeToolHooks(model: any TaskModelPort) throws -> (any ToolHookPort)? {
        if !enableShellHooks && !enableHTTPHooks && !enableModelHooks { return nil }
        let discoveredRoots = hookRoots + skillPluginBaseRoots
        if discoveredRoots.isEmpty { return nil }
        if runID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw Failure(code: "invalid_cli_option", message: "--run-id is required when hooks are enabled")
        }
        let plugin = ToolHookPluginConfig(
            pluginRoots: Array(Set(discoveredRoots.map(\.path))).sorted().map { URL(fileURLWithPath: $0) },
            taskRoot: taskRoot,
            sessionID: runID,
            arguments: text,
            timeoutMilliseconds: hookTimeoutMilliseconds,
            maxOutputBytes: hookMaxOutputBytes
        )
        var ports: [any ToolHookPort] = []
        if enableShellHooks {
            ports.append(ShellToolHookPort(config: ShellToolHookConfig(plugin: plugin, allowCommands: hookShellAllow)))
        }
        if enableHTTPHooks {
            ports.append(HTTPToolHookPort(config: HTTPToolHookConfig(plugin: plugin, maxResponseBytes: hookMaxOutputBytes)))
        }
        if enableModelHooks {
            ports.append(ModelToolHookPort(config: ModelToolHookConfig(plugin: plugin), model: model))
        }
        if ports.isEmpty { return nil }
        if ports.count == 1 { return ports[0] }
        return CompositeToolHookPort(ports)
    }

    func makeModelPort() throws -> any TaskModelPort {
        switch normalizedProviderName {
        case "deterministic":
            return DeterministicModelPort()
        case "chatgpt", "openai", "apixy":
            return ASASoaModelPort(config: modelConfig)
        default:
            throw Failure(code: "invalid_cli_option", message: "unsupported provider \(normalizedProviderName)")
        }
    }

    private var resolvedSkillRoot: URL {
        skillRoot ?? taskRoot.appendingPathComponent(".claude/skills", isDirectory: true)
    }

    private var resolvedCommandRoot: URL {
        commandRoot ?? taskRoot.appendingPathComponent(".claude/commands", isDirectory: true)
    }

    private var skillPluginBaseRoots: [URL] {
        skillPluginRoots.compactMap { $0.root ?? $0.skillRoot.deletingLastPathComponent() }
    }
}
