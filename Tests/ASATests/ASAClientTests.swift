import Foundation
import Testing
import ASA

@Suite("ASA public facade")
struct ASAClientTests {
    @Test func deterministicClientRunsThroughFacade() async throws {
        let root = temporaryDirectory("asa-public-facade")
        let client = ASAClient(configuration: ASAClient.Configuration(
            provider: .deterministic,
            taskRoot: root.path,
            journalRoot: root.appendingPathComponent("journals"),
            effectRoot: root.appendingPathComponent("effects")
        ))

        let result = try await client.run(text: "Reply with exactly OK", runID: "facade-run")

        #expect(result.runID == "facade-run")
        #expect(result.output == "OK")
        #expect(result.phase == "done")
        #expect(result.verificationPassed)
        #expect(FileManager.default.fileExists(atPath: result.journalPath))
    }
}

private func temporaryDirectory(_ name: String) -> URL {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(name + "-" + UUID().uuidString, isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}
