import Foundation
import Testing
@testable import ASACommand
import soaKit

@Suite("ASA command routing")
struct CommandRouteTests {
    @Test func noArgumentsReturnTopLevelHelp() throws {
        let route = try CommandRoute.parse(["asa"])
        guard case .help(let text) = route else {
            Issue.record("expected help route")
            return
        }
        #expect(text.contains("run"))
        #expect(text.contains("send <prompt>"))
    }

    @Test func shortGlobalHelpReturnsTopLevelHelp() throws {
        let route = try CommandRoute.parse(["asa", "-h"])
        guard case .help(let text) = route else {
            Issue.record("expected help route")
            return
        }
        #expect(text.contains("run"))
        #expect(text.contains("send <prompt>"))
    }

    @Test func providerCommandsDelegateAfterGlobalProviderOptions() throws {
        let route = try CommandRoute.parse([
            "asa",
            "--api-key",
            "--default-model", "gpt-5.4",
            "send",
            "hello"
        ])
        guard case .provider = route else {
            Issue.record("expected provider route")
            return
        }
    }

    @Test func runCommandParsesGlobalAndRuntimeOptions() throws {
        let route = try CommandRoute.parse([
            "asa",
            "--api-key",
            "--auth-path", "/tmp/auth.json",
            "--auth-home", "/tmp",
            "--base-url", "https://provider.test",
            "--default-model", "gpt-5.4",
            "--default-effort", "low",
            "--client-version", "codex-test/1.0",
            "run",
            "--json",
            "--run-id", "run-1",
            "--model", "gpt-5.5",
            "--effort", "high",
            "--text", "answer"
        ])
        guard case .run(let options) = route else {
            Issue.record("expected run route")
            return
        }
        #expect(options.json)
        #expect(options.runID == "run-1")
        #expect(options.text == "answer")
        #expect(options.provider.useAPIKeyTransport)
        #expect(options.provider.configuration.authPath == "/tmp/auth.json")
        #expect(options.provider.configuration.authHome == "/tmp")
        #expect(options.provider.configuration.responsesBaseURL == "https://provider.test")
        #expect(options.provider.configuration.defaultModel == "gpt-5.4")
        #expect(options.provider.configuration.clientVersion == "codex-test/1.0")
        #expect(options.modelOverride == "gpt-5.5")
        #expect(options.effortOverride == "high")
        #expect(options.modelConfig.defaultModel == "gpt-5.5")
        #expect(options.modelConfig.defaultReasoningEffort == "high")
        #expect(options.modelConfig.clientVersion == "codex-test/1.0")
    }

    @Test func providerStatusDelegatesToProviderSurface() throws {
        let route = try CommandRoute.parse([
            "asa",
            "--provider", "openai",
            "provider-status",
            "--json"
        ])
        guard case .provider = route else {
            Issue.record("expected provider route")
            return
        }
    }

    @Test func directSkillInvocationIsLiftedOutOfTaskText() throws {
        let route = try CommandRoute.parse([
            "asa",
            "run",
            "/summarize",
            "answer",
            "this"
        ])
        guard case .run(let options) = route else {
            Issue.record("expected run route")
            return
        }
        #expect(options.skills == ["summarize"])
        #expect(options.text == "answer this")
    }

    @Test func explicitTextIsNotReplacedByRemainingPositionals() throws {
        let route = try CommandRoute.parse([
            "asa",
            "run",
            "--text", "explicit task",
            "ignored",
            "positionals"
        ])
        guard case .run(let options) = route else {
            Issue.record("expected run route")
            return
        }
        #expect(options.text == "explicit task")
    }

    @Test func skillListDoesNotRequireTaskText() throws {
        let route = try CommandRoute.parse([
            "asa",
            "run",
            "--skill-list"
        ])
        guard case .run(let options) = route else {
            Issue.record("expected run route")
            return
        }
        #expect(options.skillList)
        #expect(options.text.isEmpty)
    }

    @Test func skillListUsesDefaultClaudeRootsUnderTaskRoot() throws {
        let root = temporaryDirectory("asa-command-skill-list")
        let skillRoot = root.appendingPathComponent(".claude/skills/demo")
        try FileManager.default.createDirectory(at: skillRoot, withIntermediateDirectories: true)
        try """
        ---
        name: demo
        description: Demo skill
        ---
        Demo.
        """.write(to: skillRoot.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        let commandRoot = root.appendingPathComponent(".claude/commands")
        try FileManager.default.createDirectory(at: commandRoot, withIntermediateDirectories: true)
        try """
        ---
        description: Build command
        ---
        Build.
        """.write(to: commandRoot.appendingPathComponent("build.md"), atomically: true, encoding: .utf8)

        var options = RunOptions(provider: ParsedGlobalProviderOptions())
        options.taskRoot = root

        let text = try options.skillListText()
        #expect(text.contains("demo\tDemo skill"))
        #expect(text.contains("build\tBuild command"))
    }

    @Test func enabledHooksWithoutRootsDoNotCreateHookPort() throws {
        var options = RunOptions(provider: ParsedGlobalProviderOptions(providerName: "deterministic"))
        options.enableShellHooks = true
        options.runID = "run-1"

        let hooks = try options.makeToolHooks(model: try options.makeModelPort())
        #expect(hooks == nil)
    }

    @Test func openAICompatibleProvidersUseAPIKeyTransport() throws {
        let openAI = RunOptions(provider: ParsedGlobalProviderOptions(providerName: "openai"))
        let apixy = RunOptions(provider: ParsedGlobalProviderOptions(providerName: "apixy"))
        let chatGPT = RunOptions(provider: ParsedGlobalProviderOptions(providerName: "chatgpt"))

        #expect(openAI.modelConfig.preferredTransportKind == .openAIAPI)
        #expect(apixy.modelConfig.preferredTransportKind == .openAIAPI)
        #expect(chatGPT.modelConfig.preferredTransportKind == .chatGPTBackend)
    }
}

private func temporaryDirectory(_ name: String) -> URL {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(name)
        .appendingPathComponent(UUID().uuidString)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}
