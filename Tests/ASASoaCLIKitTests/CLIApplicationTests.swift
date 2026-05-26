import XCTest
@testable import ASASoaCLIKit

final class CLIApplicationTests: XCTestCase {
    func testHelpWhenNoArgumentsProvided() async {
        let result = await CLIApplication().run(arguments: ["soa"])
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertTrue(result.stdout.contains("Usage:"))
    }

    func testUnknownCommandReturnsFailure() async {
        let result = await CLIApplication().run(arguments: ["soa", "unknown"])
        XCTAssertEqual(result.exitCode, 1)
        XCTAssertTrue(result.stderr.contains("unknown command"))
    }

    func testAuthRefreshRejectsAPIKeyTransport() async {
        let result = await CLIApplication().run(arguments: ["soa", "--api-key", "auth", "refresh"])
        XCTAssertEqual(result.exitCode, 1)
        XCTAssertTrue(result.stderr.contains("--api-key cannot be used with auth refresh"))
    }

    func testDeterministicProviderStatusRendersWithoutAuth() async {
        let result = await CLIApplication().run(arguments: ["soa", "--provider", "deterministic", "provider-status"])
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertTrue(result.stdout.contains("provider=deterministic"))
        XCTAssertTrue(result.stdout.contains("ready=true"))
    }
}

// SAFETY: XCTest creates a fresh instance per test case and this test case stores no mutable instance state.
// Shared mutable test fixtures in this file are protected by explicit locks or reset in setUp/tearDown.
extension CLIApplicationTests: @unchecked Sendable {}
