import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if os(Linux)
import Glibc
#else
import Darwin
#endif
import Testing
import ASACore
import ASAAdapters
import ASALocalAdapters
import soaKit

@Suite("Workspace path resolver")
struct WorkspacePathResolverTests {
    @Test func resolverKeepsRelativePathInsideRoot() throws {
        let root = temporaryDirectory("asa-resolver")
        let resolver = try WorkspacePathResolver(taskRoot: root.path)
        let resolved = try resolver.resolve("dir/../file.txt")
        #expect(resolved.displayPath == "file.txt")
        #expect(resolved.absolutePath.hasPrefix(root.resolvingSymlinksInPath().path + "/"))
    }

    @Test func resolverRejectsAbsoluteAndParentEscape() throws {
        let root = temporaryDirectory("asa-resolver-reject")
        let resolver = try WorkspacePathResolver(taskRoot: root.path)
        #expect(throws: Failure.self) { try resolver.resolve("/etc/passwd") }
        #expect(throws: Failure.self) { try resolver.resolve("../outside.txt") }
    }

    @Test func resolverRejectsSymlinkEscape() throws {
        let root = temporaryDirectory("asa-resolver-link")
        let outside = temporaryDirectory("asa-outside")
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("out"), withDestinationURL: outside)
        let resolver = try WorkspacePathResolver(taskRoot: root.path)
        #expect(throws: Failure.self) { try resolver.resolve("out/file.txt") }
    }
}

@Suite("File policy")
struct FilePolicyTests {
    @Test func denyRuleTakesPrecedenceOverAllowRule() throws {
        let policy = FilePolicy(rules: [
            FilePolicyRule(decision: .allow, tool: "read", pathPrefix: "src"),
            FilePolicyRule(decision: .deny, tool: "read", pathPrefix: "src/private")
        ])
        try policy.authorize(tool: "read", path: "src/main.swift")
        #expect(throws: Failure.self) { try policy.authorize(tool: "read", path: "src/private/secret.swift") }
    }

    @Test func nonEmptyPolicyFailsClosedWithoutAllow() throws {
        let policy = FilePolicy(rules: [FilePolicyRule(decision: .allow, tool: "read", pathPrefix: "docs")])
        #expect(throws: Failure.self) { try policy.authorize(tool: "write", path: "docs/a.md") }
    }
}

@Suite("Local file port")
struct LocalFilePortTests {
    @Test func existingFileWriteRequiresFreshRead() async throws {
        let root = temporaryDirectory("asa-file-fresh")
        let fileURL = root.appendingPathComponent("a.txt")
        try "before".write(to: fileURL, atomically: true, encoding: .utf8)
        let port = try LocalFilePort(taskRoot: root.path)
        let write = WriteFileCommand(path: "a.txt", content: "after", key: "k")
        do {
            _ = try await port.write(write)
            Issue.record("expected fresh_read_required")
        } catch let failure as Failure {
            #expect(failure.code == "fresh_read_required")
        }
        _ = try await port.read(ReadFileCommand(path: "a.txt", key: "r"))
        let snapshot = try await port.write(write)
        #expect(snapshot.content == "after")
    }

    @Test func editRejectsAmbiguousOldString() async throws {
        let root = temporaryDirectory("asa-file-edit")
        try "a a".write(to: root.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        let port = try LocalFilePort(taskRoot: root.path)
        _ = try await port.read(ReadFileCommand(path: "a.txt", key: "r"))
        do {
            _ = try await port.edit(EditFileCommand(path: "a.txt", oldString: "a", newString: "b", key: "e"))
            Issue.record("expected ambiguous_edit")
        } catch let failure as Failure {
            #expect(failure.code == "ambiguous_edit")
        }
    }

    @Test func readCompactsLargeSnapshotWithoutLosingDigestMetadata() async throws {
        let root = temporaryDirectory("asa-file-compact")
        try "0123456789abcdef".write(to: root.appendingPathComponent("large.txt"), atomically: true, encoding: .utf8)
        let port = try LocalFilePort(taskRoot: root.path, limits: FileContentLimits(maxSnapshotBytes: 6))
        let snapshot = try await port.read(ReadFileCommand(path: "large.txt", key: "r"))
        #expect(snapshot.compacted)
        #expect(snapshot.byteSize == 16)
        #expect(snapshot.content.contains("[file content truncated: snapshot byte budget exceeded]"))
        #expect(!snapshot.digest.isEmpty)
    }
}

@Suite("Local evidence and disabled web")
struct EvidenceAndWebTests {
    @Test func localEvidenceGrepReturnsBoundedMatches() async throws {
        let root = temporaryDirectory("asa-evidence")
        try "alpha\nbeta\nalpha again".write(to: root.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        let evidence = try LocalEvidencePort(taskRoot: root.path, limits: EvidenceLimits(maxItems: 1, maxBytesPerItem: 100))
        let results = try await evidence.grep(GrepEvidenceCommand(pattern: "alpha", glob: "*.txt", key: "g"))
        #expect(results.count == 1)
        #expect(results[0].contains("a.txt:1"))
    }

    @Test func localEvidenceRejectsOversizedFileBeforePromptUse() async throws {
        let root = temporaryDirectory("asa-evidence-large")
        try "0123456789".write(to: root.appendingPathComponent("large.txt"), atomically: true, encoding: .utf8)
        let evidence = try LocalEvidencePort(taskRoot: root.path, limits: EvidenceLimits(maxItems: 1, maxBytesPerItem: 100, maxFileBytes: 4))
        do {
            _ = try await evidence.read(ReadEvidenceCommand(path: "large.txt", offset: 0, limit: 1, key: "r"))
            Issue.record("expected evidence_file_too_large")
        } catch let failure as Failure {
            #expect(failure.code == "evidence_file_too_large")
        }
    }

    @Test func disabledWebPortFailsClosed() async throws {
        let web = DisabledWebPort()
        do {
            _ = try await web.fetch(WebFetchCommand(url: "https://example.com", key: "w"))
            Issue.record("expected disabled web failure")
        } catch let failure as Failure {
            #expect(failure.code == "web_fetch_unavailable")
        }
    }
}

private func temporaryDirectory(_ name: String) -> URL {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(name)
        .appendingPathComponent(UUID().uuidString)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}

private func openAIAuthJSON() throws -> String {
    let root = temporaryDirectory("asa-soa-auth")
    let path = root.appendingPathComponent("auth.json")
    try #"{"OPENAI_API_KEY":"sk-test"}"#.write(to: path, atomically: true, encoding: .utf8)
    return path.path
}

@Suite("ASA soa model port")
struct ASASoaModelPortTests {
    @Test func modelPortBuildsResponsesRequestFromASAContract() async throws {
        let host = "provider-contract.test"
        URLProtocolStub.install(host: host) { request in
            let body = String(data: requestBodyData(request), encoding: .utf8) ?? ""
            #expect(request.url?.absoluteString == "https://\(host)/v1/responses")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test")
            #expect(body.contains(#""model":"gpt-5.4""#))
            #expect(body.contains(#""effort":"medium""#))
            #expect(body.contains("ACTION CONTRACT"))
            #expect(body.contains("[GOAL]\\nanswer"))
            return StubHTTPResult(statusCode: 200, body: Data(#"{"output":[{"content":[{"type":"output_text","text":"final answer"}]}]}"#.utf8))
        }

        let port = ASASoaModelPort(config: ASASoaModelConfig(
            authPath: try openAIAuthJSON(),
            preferredTransportKind: .openAIAPI,
            responsesBaseURL: "https://\(host)",
            defaultModel: "gpt-5.4",
            defaultReasoningEffort: "medium"
        ), makeClient: makeStubSoaClient)

        let output = try await port.complete(ModelCommand(purpose: "act", input: PromptInput(goal: "answer"), key: "k"))
        #expect(output == .finalText("final answer"))
    }

    @Test func modelPortTruncatesPromptBeforeSending() async throws {
        let host = "provider-truncate.test"
        URLProtocolStub.install(host: host) { request in
            let body = String(data: requestBodyData(request), encoding: .utf8) ?? ""
            #expect(body.contains("prompt truncated: byte budget exceeded"))
            return StubHTTPResult(statusCode: 200, body: Data(#"{"output":[{"content":[{"type":"output_text","text":"ok"}]}]}"#.utf8))
        }

        let port = ASASoaModelPort(config: ASASoaModelConfig(
            authPath: try openAIAuthJSON(),
            preferredTransportKind: .openAIAPI,
            responsesBaseURL: "https://\(host)",
            defaultModel: "gpt-5.4",
            maxPromptBytes: 700
        ), makeClient: makeStubSoaClient)

        let largeFile = FileSnapshot(path: "large.txt", content: String(repeating: "x", count: 2_000), digest: "d", byteSize: 2_000, lineCount: 1, compacted: true)
        _ = try await port.complete(ModelCommand(purpose: "act", input: PromptInput(goal: "answer", files: [largeFile]), key: "k"))
    }

    @Test func modelPortFallsBackToPrettyPrintedBodyAndParsesAction() async throws {
        let host = "provider-fallback.test"
        URLProtocolStub.install(host: host) { _ in
            StubHTTPResult(statusCode: 200, body: Data(#"{"type":"read","path":"README.md"}"#.utf8))
        }

        let port = ASASoaModelPort(config: ASASoaModelConfig(
            authPath: try openAIAuthJSON(),
            preferredTransportKind: .openAIAPI,
            responsesBaseURL: "https://\(host)",
            defaultModel: "gpt-5.4"
        ), makeClient: makeStubSoaClient)

        let output = try await port.complete(ModelCommand(purpose: "act", input: PromptInput(goal: "answer"), key: "k"))
        #expect(output == .action(ActionProposal(type: .read, path: "README.md")))
    }

    @Test func modelPortFailsWhenResponseExceedsConfiguredByteLimit() async throws {
        let host = "provider-limit.test"
        URLProtocolStub.install(host: host) { _ in
            let text = String(repeating: "x", count: 128)
            return StubHTTPResult(statusCode: 200, body: Data(#"{"output":[{"content":[{"type":"output_text","text":"\#(text)"}]}]}"#.utf8))
        }

        let port = ASASoaModelPort(config: ASASoaModelConfig(
            authPath: try openAIAuthJSON(),
            preferredTransportKind: .openAIAPI,
            responsesBaseURL: "https://\(host)",
            defaultModel: "gpt-5.4",
            maxResponseBytes: 16
        ), makeClient: makeStubSoaClient)

        do {
            _ = try await port.complete(ModelCommand(purpose: "act", input: PromptInput(goal: "answer"), key: "k"))
            Issue.record("expected provider_http_error")
        } catch let failure as Failure {
            #expect(failure.code == "provider_http_error")
            #expect(failure.message.contains("response body exceeded 16 bytes"))
        }
    }

    @Test func modelPortMapsAuthErrorsToASAFailures() async throws {
        let port = ASASoaModelPort(config: ASASoaModelConfig(
            authPath: temporaryDirectory("asa-soa-missing").appendingPathComponent("auth.json").path,
            preferredTransportKind: .openAIAPI,
            responsesBaseURL: "https://provider.test",
            defaultModel: "gpt-5.4"
        ), makeClient: makeStubSoaClient)

        do {
            _ = try await port.complete(ModelCommand(purpose: "act", input: PromptInput(goal: "answer"), key: "k"))
            Issue.record("expected provider_auth_missing")
        } catch let failure as Failure {
            #expect(failure.code == "provider_auth_missing")
        }
    }

    @Test func modelPortSupportsLocalFakeResponsesRelaySmoke() async throws {
        let relay = try FakeResponsesRelay.start(responseText: "relay ok")
        defer { relay.stop() }

        let port = ASASoaModelPort(config: ASASoaModelConfig(
            authPath: try openAIAuthJSON(),
            preferredTransportKind: .openAIAPI,
            responsesBaseURL: relay.baseURL.absoluteString,
            defaultModel: "gpt-5.4"
        ))

        let output = try await port.complete(ModelCommand(purpose: "act", input: PromptInput(goal: "answer"), key: "k"))
        #expect(output == .finalText("relay ok"))
    }
}

@Suite("HTTP web port")
struct HTTPWebPortTests {
    @Test func fetchRejectsLocalhostBeforeTransport() async throws {
        let transport = FixedHTTPTransport(response: HTTPResponse(statusCode: 200, body: Data("body".utf8)))
        let port = HTTPWebPort(transport: transport)
        do {
            _ = try await port.fetch(WebFetchCommand(url: "http://localhost/a", key: "w"))
            Issue.record("expected private_web_target")
        } catch let failure as Failure {
            #expect(failure.code == "private_web_target")
            #expect(await transport.capturedRequest() == nil)
        }
    }

    @Test func fetchReturnsBoundedEvidenceText() async throws {
        let body = Data("<html><body>alpha beta gamma delta</body></html>".utf8)
        let transport = FixedHTTPTransport(response: HTTPResponse(statusCode: 200, body: body))
        let port = HTTPWebPort(config: HTTPWebPortConfig(maxBytes: 18, timeoutMilliseconds: 3456), transport: transport)
        let evidence = try await port.fetch(WebFetchCommand(url: "https://example.com/a", key: "w"))
        #expect(evidence.count == 1)
        #expect(evidence[0].contains("web_fetch url=https://example.com/a"))
        #expect(evidence[0].contains("[truncated]"))
        #expect(await transport.capturedRequest()?.timeoutMilliseconds == 3456)
    }

    @Test func searchRequiresConfiguredEndpoint() async throws {
        let port = HTTPWebPort()
        do {
            _ = try await port.search(WebSearchCommand(query: "swift", key: "s"))
            Issue.record("expected web_search_unavailable")
        } catch let failure as Failure {
            #expect(failure.code == "web_search_unavailable")
        }
    }
    @Test func fetchDetectsRedirectLoopFromTransportHeaders() async throws {
        let transport = FixedHTTPTransport(responses: [
            HTTPResponse(statusCode: 302, body: Data(), headers: ["Location": "https://example.com/b"]),
            HTTPResponse(statusCode: 302, body: Data(), headers: ["Location": "https://example.com/a"])
        ])
        let port = HTTPWebPort(config: HTTPWebPortConfig(maxRedirects: 3), transport: transport)
        do {
            _ = try await port.fetch(WebFetchCommand(url: "https://example.com/a", key: "w"))
            Issue.record("expected web_redirect_loop")
        } catch let failure as Failure {
            #expect(failure.code == "web_redirect_loop")
        }
    }

    @Test func fetchBlockedPageFallsBackToConfiguredSearchEndpoint() async throws {
        let transport = FixedHTTPTransport(responses: [
            HTTPResponse(statusCode: 403, body: Data("access denied".utf8)),
            HTTPResponse(statusCode: 200, body: Data("fallback result".utf8))
        ])
        let port = HTTPWebPort(
            config: HTTPWebPortConfig(searchEndpoint: URL(string: "https://search.example/api")!),
            transport: transport
        )
        let evidence = try await port.fetch(WebFetchCommand(url: "https://example.com/blocked", key: "w"))
        #expect(evidence.count == 1)
        #expect(evidence[0].contains("web_fetch_fallback url=https://example.com/blocked"))
        #expect(evidence[0].contains("web_search query=https://example.com/blocked"))
        #expect(evidence[0].contains("fallback result"))
    }
}

@Suite("Skill prompt loader")
struct SkillPromptLoaderTests {
    @Test func loadsDirectorySkillAsPromptOnlyBlock() throws {
        let root = temporaryDirectory("asa-skills")
        let skill = root.appendingPathComponent("summarize")
        try FileManager.default.createDirectory(at: skill, withIntermediateDirectories: true)
        try """
        ---
        name: summarize
        description: Summarize input
        allowed-tools: Read, Grep
        ---
        Use concise summaries.
        """.write(to: skill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let blocks = try SkillPromptLoader().loadSelected(SkillLoadConfig(skillRoot: root, selectedNames: ["/summarize"], sessionID: "run"))
        #expect(blocks.count == 1)
        #expect(blocks[0].name == "summarize")
        #expect(blocks[0].kind == .directory)
        #expect(blocks[0].rendered.contains("# Skill: summarize"))
        #expect(blocks[0].rendered.contains("allowed-tools: Read, Grep"))
        #expect(blocks[0].rendered.contains("Use concise summaries."))
        #expect(!blocks[0].compacted)
    }

    @Test func expandsClaudeSkillArgumentsAndSessionVariables() throws {
        let root = temporaryDirectory("asa-skills-args")
        let skill = root.appendingPathComponent("fix-issue")
        try FileManager.default.createDirectory(at: skill, withIntermediateDirectories: true)
        try """
        ---
        name: fix-issue
        description: Fix an issue
        arguments:
          - issue
          - branch
        ---
        Fix $issue on $branch. Indexed=$ARGUMENTS[0]/$0. Session=${CLAUDE_SESSION_ID}. Dir=${CLAUDE_SKILL_DIR}.
        """.write(to: skill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let blocks = try SkillPromptLoader().loadSelected(SkillLoadConfig(
            skillRoot: root,
            selectedNames: ["fix-issue"],
            arguments: #"123 "feature branch""#,
            sessionID: "session-1"
        ))
        let rendered = blocks[0].rendered
        #expect(rendered.contains("Fix 123 on feature branch."))
        #expect(rendered.contains("Indexed=123/123."))
        #expect(rendered.contains("Session=session-1."))
        #expect(rendered.contains("Dir=\(skill.path)."))
    }

    @Test func appendsArgumentsWhenSkillHasNoArgumentPlaceholder() throws {
        let root = temporaryDirectory("asa-skills-append-args")
        let skill = root.appendingPathComponent("summarize")
        try FileManager.default.createDirectory(at: skill, withIntermediateDirectories: true)
        try """
        ---
        description: Summarize input
        ---
        Summarize concisely.
        """.write(to: skill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let blocks = try SkillPromptLoader().loadSelected(SkillLoadConfig(skillRoot: root, selectedNames: ["summarize"], arguments: "alpha beta"))
        #expect(blocks[0].rendered.contains("ARGUMENTS: alpha beta"))
    }

    @Test func compactsRenderedSkillBlockToPromptBudget() throws {
        let root = temporaryDirectory("asa-skills-compact")
        let skill = root.appendingPathComponent("compact")
        try FileManager.default.createDirectory(at: skill, withIntermediateDirectories: true)
        try """
        ---
        description: Compact large skill
        ---
        \(String(repeating: "x", count: 200))
        """.write(to: skill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let blocks = try SkillPromptLoader().loadSelected(SkillLoadConfig(skillRoot: root, selectedNames: ["compact"], maxRenderedBytes: 120))
        #expect(blocks[0].compacted)
        #expect(blocks[0].rendered.contains("[skill truncated: byte budget exceeded]"))
    }

    @Test func dynamicSkillShellContextFailsClosed() throws {
        let root = temporaryDirectory("asa-skills-dynamic")
        let skill = root.appendingPathComponent("dynamic")
        try FileManager.default.createDirectory(at: skill, withIntermediateDirectories: true)
        try """
        ---
        description: Dynamic skill
        ---
        Inspect this before responding: !`git status --short`
        """.write(to: skill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        do {
            _ = try SkillPromptLoader().loadSelected(SkillLoadConfig(skillRoot: root, selectedNames: ["dynamic"]))
            Issue.record("expected dynamic skill context rejection")
        } catch let failure as Failure {
            #expect(failure.code == "skill_dynamic_context_not_supported")
        }
    }

    @Test func rejectsDuplicateSelectedSkills() throws {
        let root = temporaryDirectory("asa-skills-dup")
        #expect(throws: Failure.self) {
            _ = try SkillPromptLoader().loadSelected(SkillLoadConfig(skillRoot: root, selectedNames: ["summarize", "/summarize"]))
        }
    }

    @Test func missingSkillFailsClosed() throws {
        let root = temporaryDirectory("asa-skills-missing")
        do {
            _ = try SkillPromptLoader().loadSelected(SkillLoadConfig(skillRoot: root, selectedNames: ["missing"]))
            Issue.record("expected skill_not_found")
        } catch let failure as Failure {
            #expect(failure.code == "skill_not_found")
        }
    }

    @Test func oversizedSkillFailsClosed() throws {
        let root = temporaryDirectory("asa-skills-large")
        let skill = root.appendingPathComponent("large")
        try FileManager.default.createDirectory(at: skill, withIntermediateDirectories: true)
        try """
        ---
        name: large
        ---
        abcdef
        """.write(to: skill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        do {
            _ = try SkillPromptLoader().loadSelected(SkillLoadConfig(skillRoot: root, selectedNames: ["large"], maxBytes: 8))
            Issue.record("expected skill_too_large")
        } catch let failure as Failure {
            #expect(failure.code == "skill_too_large")
        }
    }

    @Test func loaderRejectsEmptyFrontmatterKey() throws {
        let root = temporaryDirectory("asa-skills-empty-key")
        let skill = root.appendingPathComponent("empty-key")
        try FileManager.default.createDirectory(at: skill, withIntermediateDirectories: true)
        try """
        ---
        : ignored
        ---
        Body.
        """.write(to: skill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        do {
            _ = try SkillPromptLoader().loadSelected(SkillLoadConfig(skillRoot: root, selectedNames: ["empty-key"]))
            Issue.record("expected invalid_skill_frontmatter")
        } catch let failure as Failure {
            #expect(failure.code == "invalid_skill_frontmatter")
        }
    }

    @Test func inventoryListsPluginManifestCustomSkillAndCommandPaths() throws {
        let pluginRoot = temporaryDirectory("asa-plugin-inventory")
        try FileManager.default.createDirectory(at: pluginRoot.appendingPathComponent(".claude-plugin"), withIntermediateDirectories: true)
        try """
        {"name":"portable-demo","skills":"./custom-skills","commands":"./custom-commands"}
        """.write(to: pluginRoot.appendingPathComponent(".claude-plugin/plugin.json"), atomically: true, encoding: .utf8)
        let skillsRoot = pluginRoot.appendingPathComponent("custom-skills/code-review")
        try FileManager.default.createDirectory(at: skillsRoot, withIntermediateDirectories: true)
        try """
        ---
        name: code-review
        description: Review code
        ---
        Review code.
        """.write(to: skillsRoot.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        let commandsRoot = pluginRoot.appendingPathComponent("custom-commands")
        try FileManager.default.createDirectory(at: commandsRoot, withIntermediateDirectories: true)
        try """
        ---
        description: Deploy command
        ---
        Deploy.
        """.write(to: commandsRoot.appendingPathComponent("deploy.md"), atomically: true, encoding: .utf8)

        let infos = try SkillInventory.listAvailable(SkillInventoryConfig(
            skillRoot: temporaryDirectory("asa-empty-skills"),
            commandRoot: temporaryDirectory("asa-empty-commands"),
            pluginRoots: [SkillPluginRoot(name: "", skillRoot: pluginRoot.appendingPathComponent("skills"), commandRoot: pluginRoot.appendingPathComponent("commands"), root: pluginRoot)]
        ))
        let names = infos.map(\.name)
        #expect(names.contains("portable-demo:code-review"))
        #expect(names.contains("portable-demo:deploy"))
    }

    @Test func inventoryKeepsListingSkillWithEmptyFrontmatterKey() throws {
        let root = temporaryDirectory("asa-inventory-empty-key")
        let skill = root.appendingPathComponent("empty-key")
        try FileManager.default.createDirectory(at: skill, withIntermediateDirectories: true)
        try """
        ---
        : ignored
        description: Listed skill
        ---
        Body.
        """.write(to: skill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let infos = try SkillInventory.listAvailable(SkillInventoryConfig(skillRoot: root))
        #expect(infos.map(\.name).contains("empty-key"))
    }

    @Test func pluginManifestDirectSkillRootUsesFrontmatterName() throws {
        let pluginRoot = temporaryDirectory("asa-plugin-direct")
        try FileManager.default.createDirectory(at: pluginRoot.appendingPathComponent(".claude-plugin"), withIntermediateDirectories: true)
        try """
        {"name":"portable-demo","skills":"./single-skill"}
        """.write(to: pluginRoot.appendingPathComponent(".claude-plugin/plugin.json"), atomically: true, encoding: .utf8)
        let directSkill = pluginRoot.appendingPathComponent("single-skill")
        try FileManager.default.createDirectory(at: directSkill, withIntermediateDirectories: true)
        try """
        ---
        name: custom-name
        description: Direct skill
        ---
        Root: ${CLAUDE_PLUGIN_ROOT}
        """.write(to: directSkill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let blocks = try SkillPromptLoader().loadSelected(SkillLoadConfig(
            skillRoot: temporaryDirectory("asa-empty-skills"),
            commandRoot: temporaryDirectory("asa-empty-commands"),
            selectedNames: ["portable-demo:custom-name"],
            pluginRoots: [SkillPluginRoot(name: "", skillRoot: pluginRoot.appendingPathComponent("skills"), commandRoot: pluginRoot.appendingPathComponent("commands"), root: pluginRoot)]
        ))
        #expect(blocks.count == 1)
        #expect(blocks[0].pluginName == "portable-demo")
        #expect(blocks[0].rendered.contains(pluginRoot.path))
    }

    @Test func skillReferencesAreInlinedWithinBudget() throws {
        let root = temporaryDirectory("asa-skills-refs")
        let skill = root.appendingPathComponent("summarize")
        try FileManager.default.createDirectory(at: skill.appendingPathComponent("references"), withIntermediateDirectories: true)
        try """
        ---
        description: Summarize input
        ---
        Use concise summaries.
        """.write(to: skill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try "Reference fact: prefer short answers.".write(
            to: skill.appendingPathComponent("references/guide.md"),
            atomically: true,
            encoding: .utf8
        )

        let blocks = try SkillPromptLoader().loadSelected(SkillLoadConfig(skillRoot: root, selectedNames: ["summarize"]))
        #expect(blocks[0].rendered.contains("bundled_references: references/guide.md"))
        #expect(blocks[0].rendered.contains("Reference fact: prefer short answers."))
    }
}


@Suite("Tool hook adapters")
struct ToolHookAdapterTests {
    @Test func httpToolHookBlocksFromPluginHookDecision() async throws {
        let root = temporaryDirectory("asa-http-hook")
        try writeHookFile(root: root, body: #"""
        {
          "hooks": {
            "PreToolUse": [
              {"matcher":"Read","hooks":[{"type":"http","url":"https://hook.test/decide","headers":{"X-Test":"yes"}}]}
            ]
          }
        }
        """#)
        let transport = FixedHTTPTransport(response: HTTPResponse(statusCode: 200, body: Data(#"{"decision":"block","reason":"policy"}"#.utf8)))
        let port = HTTPToolHookPort(config: HTTPToolHookConfig(plugin: ToolHookPluginConfig(pluginRoots: [root])), transport: transport)
        let result = try await port.beforeToolUse(ToolHookEvent(
            runID: "run",
            event: .preToolUse,
            toolName: "Read",
            toolInputJSON: #"{"path":"a.txt"}"#
        ))
        #expect(result.block)
        #expect(result.message == "policy")
        let request = await transport.capturedRequest()
        #expect(request?.url.absoluteString == "https://hook.test/decide")
        #expect(request?.method == "POST")
        #expect(request?.headers["X-Test"] == "yes")
        let body = String(data: request?.body ?? Data(), encoding: .utf8) ?? ""
        #expect(body.contains(#""hook_event_name":"PreToolUse""#))
        #expect(body.contains(#""tool_name":"Read""#))
    }

    @Test func shellToolHookRequiresAllowlistBeforeExecution() async throws {
        let root = temporaryDirectory("asa-shell-hook-deny")
        let marker = root.appendingPathComponent("marker.txt")
        try writeHookFile(root: root, body: """
        {
          "hooks": {
            "PreToolUse": [
              {"matcher":"Read","hooks":[{"type":"command","command":"echo unsafe > marker.txt","shell":"sh"}]}
            ]
          }
        }
        """)
        let port = ShellToolHookPort(config: ShellToolHookConfig(
            plugin: ToolHookPluginConfig(pluginRoots: [root], taskRoot: root),
            allowCommands: []
        ))
        let result = try await port.beforeToolUse(ToolHookEvent(runID: "run", event: .preToolUse, toolName: "Read"))
        #expect(result.block)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @Test func shellToolHookExitTwoBlocksPreToolUse() async throws {
        let root = temporaryDirectory("asa-shell-hook-exit")
        try writeHookFile(root: root, body: """
        {
          "hooks": {
            "PreToolUse": [
              {"matcher":"Read","hooks":[{"type":"command","command":"echo denied >&2; exit 2","shell":"sh"}]}
            ]
          }
        }
        """)
        let port = ShellToolHookPort(config: ShellToolHookConfig(
            plugin: ToolHookPluginConfig(pluginRoots: [root], taskRoot: root),
            allowCommands: ["Bash(echo:*)", "Bash(exit:*)"]
        ))
        let result = try await port.beforeToolUse(ToolHookEvent(runID: "run", event: .preToolUse, toolName: "Read"))
        #expect(result.block)
        #expect(result.message.contains("denied"))
    }

    @Test func modelToolHookBlocksFromJSONDecisionAndPassesTimeout() async throws {
        let root = temporaryDirectory("asa-model-hook")
        try writeHookFile(root: root, body: """
        {
          "hooks": {
            "PreToolUse": [
              {"matcher":"Read","hooks":[{"type":"model","prompt":"Review $ARGUMENTS","timeout":3}]}
            ]
          }
        }
        """)
        let model = FixedHookModelPort(output: .finalText(#"{"ok":false,"reason":"model denied"}"#))
        let port = ModelToolHookPort(config: ModelToolHookConfig(plugin: ToolHookPluginConfig(pluginRoots: [root])), model: model)
        let result = try await port.beforeToolUse(ToolHookEvent(
            runID: "run",
            event: .preToolUse,
            toolName: "Read",
            toolInputJSON: #"{"path":"a.txt"}"#
        ))
        #expect(result.block)
        #expect(result.message == "model denied")
        let command = await model.capturedCommand()
        #expect(command?.timeoutMilliseconds == 3000)
        #expect(command?.input.goal.contains(#""path":"a.txt""#) == true)
    }

    @Test func shellExtensionExecutesInlineAndFencedCommandsWhenEnabled() throws {
        let root = temporaryDirectory("asa-shell-extension")
        let block = SkillPromptBlock(
            name: "summarize",
            localName: "summarize",
            kind: .directory,
            sourcePath: root.appendingPathComponent("summarize/SKILL.md").path,
            rendered: """
            # Skill: summarize

            Inline: !`printf inline`
            ```!
            printf fenced
            ```
            """
        )
        let result = try ShellSkillExtension.apply(blocks: [block], config: ShellSkillExtensionConfig(
            enabled: true,
            taskRoot: root,
            sessionID: "session-1",
            arguments: "hello",
            allowCommands: ["Bash(printf:*)"]
        ))
        #expect(result.blocks[0].rendered.contains("Inline: inline"))
        #expect(result.blocks[0].rendered.contains("fenced"))
    }

    @Test func shellExtensionCollectsSessionHookContext() throws {
        let root = temporaryDirectory("asa-shell-session-hooks")
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".claude-plugin"), withIntermediateDirectories: true)
        try """
        {"hooks":"./hooks/hooks.json"}
        """.write(to: root.appendingPathComponent(".claude-plugin/plugin.json"), atomically: true, encoding: .utf8)
        try writeHookFile(root: root, body: """
        {
          "hooks": {
            "SessionStart": [
              {"matcher":"*","hooks":[{"type":"command","command":"printf session","shell":"sh"}]}
            ],
            "UserPromptSubmit": [
              {"matcher":"*","hooks":[{"type":"command","command":"printf prompt","shell":"sh"}]}
            ]
          }
        }
        """)
        let block = SkillPromptBlock(
            name: "plugin:summarize",
            localName: "summarize",
            pluginName: "plugin",
            pluginRoot: root.path,
            kind: .directory,
            sourcePath: root.appendingPathComponent("skills/summarize/SKILL.md").path,
            rendered: "# Skill: summarize"
        )
        let result = try ShellSkillExtension.apply(blocks: [block], config: ShellSkillExtensionConfig(
            enabled: true,
            taskRoot: root,
            sessionID: "session-1",
            arguments: "hello",
            allowCommands: ["Bash(printf:*)"]
        ))
        #expect(result.contextText.contains("session"))
        #expect(result.contextText.contains("prompt"))
    }
}

private func writeHookFile(root: URL, body: String) throws {
    let dir = root.appendingPathComponent("hooks")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try body.write(to: dir.appendingPathComponent("hooks.json"), atomically: true, encoding: .utf8)
}

private actor FixedHookModelPort: TaskModelPort {
    private let output: ParsedModelOutput
    private var command: ModelCommand?

    init(output: ParsedModelOutput) {
        self.output = output
    }

    func complete(_ command: ModelCommand) async throws -> ParsedModelOutput {
        self.command = command
        return output
    }

    func capturedCommand() -> ModelCommand? {
        command
    }
}

private actor FixedHTTPTransport: HTTPTransport {
    var lastRequest: HTTPRequest?
    var responses: [HTTPResponse]

    init(response: HTTPResponse) {
        self.responses = [response]
    }

    init(responses: [HTTPResponse]) {
        self.responses = responses
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        lastRequest = request
        if responses.count > 1 {
            return responses.removeFirst()
        }
        return responses.first ?? HTTPResponse(statusCode: 500, body: Data())
    }

    func capturedRequest() -> HTTPRequest? {
        lastRequest
    }
}

private struct StubHTTPResult: Sendable {
    var statusCode: Int
    var body: Data
    var headers: [String: String] = [:]
}

private final class URLProtocolStub: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handlers: [String: @Sendable (URLRequest) throws -> StubHTTPResult] = [:]

    static func install(host: String, handler: @escaping @Sendable (URLRequest) throws -> StubHTTPResult) {
        lock.lock()
        Self.handlers[host] = handler
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        Self.lock.lock()
        let handler = request.url?.host.flatMap { Self.handlers[$0] }
        Self.lock.unlock()
        do {
            guard let handler else {
                throw NSError(domain: "URLProtocolStub", code: 1)
            }
            let result = try handler(request)
            let response = HTTPURLResponse(
                url: request.url ?? URL(string: "https://stub.invalid")!,
                statusCode: result.statusCode,
                httpVersion: nil,
                headerFields: result.headers
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: result.body)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private func makeStubSession() -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [URLProtocolStub.self]
    return URLSession(configuration: configuration)
}

private func makeStubSoaClient(config: ASASoaModelConfig) throws -> SoaClient {
    let reasoning = config.defaultReasoningEffort.isEmpty
        ? nil
        : (ReasoningEffort.parseChoice(config.defaultReasoningEffort) ?? .raw(config.defaultReasoningEffort))
    return try SoaClient(
        configuration: SoaConfiguration(
            authPath: config.authPath.isEmpty ? nil : config.authPath,
            authHome: config.authHome.isEmpty ? nil : config.authHome,
            preferredTransportKind: config.preferredTransportKind,
            defaultModel: config.defaultModel.isEmpty ? nil : config.defaultModel,
            defaultReasoningEffort: reasoning,
            responsesBaseURL: config.responsesBaseURL.isEmpty ? nil : config.responsesBaseURL,
            authIssuerURL: config.authIssuerURL.isEmpty ? nil : config.authIssuerURL,
            clientVersion: config.clientVersion.isEmpty ? nil : config.clientVersion
        ),
        session: makeStubSession()
    )
}

private struct FakeResponsesRelay {
    let process: Process
    let port: Int

    var baseURL: URL {
        URL(string: "http://127.0.0.1:\(port)")!
    }

    static func start(responseText: String) throws -> FakeResponsesRelay {
        let script = """
        import http.server
        import json
        import socketserver
        import sys

        RESPONSE = json.dumps({
            "output": [{"content": [{"type": "output_text", "text": \(jsonPythonString(responseText))}]}]
        }).encode("utf-8")

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_POST(self):
                if self.path != "/v1/responses":
                    self.send_response(404)
                    self.end_headers()
                    return
                length = int(self.headers.get("Content-Length", "0"))
                _ = self.rfile.read(length)
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(RESPONSE)))
                self.end_headers()
                self.wfile.write(RESPONSE)

            def log_message(self, format, *args):
                return

        with socketserver.TCPServer(("127.0.0.1", 0), Handler) as httpd:
            print(httpd.server_address[1], flush=True)
            httpd.serve_forever()
        """

        let scriptURL = temporaryDirectory("asa-fake-relay").appendingPathComponent("relay.py")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [scriptURL.path]
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()

        guard let portLine = try waitForLine(from: stdout.fileHandleForReading, timeout: 3.0),
              let port = Int(portLine.trimmingCharacters(in: .whitespacesAndNewlines))
        else {
            process.terminate()
            let errorText = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw NSError(domain: "FakeResponsesRelay", code: 1, userInfo: [NSLocalizedDescriptionKey: "failed to start fake relay: \(errorText)"])
        }
        return FakeResponsesRelay(process: process, port: port)
    }

    func stop() {
        guard process.isRunning else { return }
        process.terminate()
        let deadline = Date().addingTimeInterval(1.0)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        if process.isRunning {
            _ = kill(process.processIdentifier, SIGKILL)
        }
        process.waitUntilExit()
    }
}

private func waitForLine(from handle: FileHandle, timeout: TimeInterval) throws -> String? {
    let deadline = Date().addingTimeInterval(timeout)
    var data = Data()
    while Date() < deadline {
        let chunk = try handle.read(upToCount: 1) ?? Data()
        if chunk.isEmpty {
            usleep(10_000)
            continue
        }
        data.append(chunk)
        if chunk == Data([0x0A]) {
            break
        }
    }
    if data.isEmpty {
        return nil
    }
    return String(data: data, encoding: .utf8)
}

private func jsonPythonString(_ value: String) -> String {
    let data = try? JSONSerialization.data(withJSONObject: [value], options: [])
    let encoded = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
    return String(encoded.dropFirst().dropLast())
}

private func requestBodyData(_ request: URLRequest) -> Data {
    if let body = request.httpBody {
        return body
    }
    guard let stream = request.httpBodyStream else {
        return Data()
    }
    stream.open()
    defer { stream.close() }
    var data = Data()
    let bufferSize = 1024
    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
    defer { buffer.deallocate() }
    while stream.hasBytesAvailable {
        let read = stream.read(buffer, maxLength: bufferSize)
        if read <= 0 { break }
        data.append(buffer, count: read)
    }
    return data
}
