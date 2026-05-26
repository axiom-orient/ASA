import XCTest
@testable import ASASoaCLIKit

final class CLIParserTests: XCTestCase {
    func testParseSendWithGlobalOverrides() throws {
        let invocation = try CLIParser().parse(arguments: [
            "soa",
            "--api-key",
            "--auth-path", "/tmp/auth.json",
            "--auth-home", "/tmp",
            "--base-url", "https://example.com",
            "--issuer", "https://issuer.example.com",
            "--client-version", "codex-test/1.0",
            "send",
            "hello",
            "--model", "gpt-5"
        ])

        XCTAssertTrue(invocation.useAPIKeyTransport)
        XCTAssertEqual(invocation.configuration.authPath, "/tmp/auth.json")
        XCTAssertEqual(invocation.configuration.authHome, "/tmp")
        XCTAssertEqual(invocation.configuration.responsesBaseURL, "https://example.com")
        XCTAssertEqual(invocation.configuration.authIssuerURL, "https://issuer.example.com")
        XCTAssertEqual(invocation.configuration.clientVersion, "codex-test/1.0")
        XCTAssertEqual(invocation.command, .send(prompt: "hello", model: "gpt-5", effort: nil))
    }

    func testParseExplicitAPIKeyValueIsRejected() throws {
        XCTAssertThrowsError(try CLIParser().parse(arguments: [
            "soa",
            "--api-key-value", "sk-cli-test",
            "send",
            "hello"
        ]))
    }

    func testParseAuthStatusCommand() throws {
        let invocation = try CLIParser().parse(arguments: ["soa", "auth", "status"])
        XCTAssertEqual(invocation.command, .authStatus)
    }

    func testParseAuthRefreshCommand() throws {
        let invocation = try CLIParser().parse(arguments: ["soa", "auth", "refresh"])
        XCTAssertEqual(invocation.command, .authRefresh)
    }

    func testParseProviderStatusWithExplicitProvider() throws {
        let invocation = try CLIParser().parse(arguments: [
            "soa",
            "--provider", "openai",
            "provider-status",
            "--json"
        ])
        XCTAssertEqual(invocation.providerName, "openai")
        XCTAssertEqual(invocation.command, .providerStatus(json: true))
    }
}
