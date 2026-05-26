import Foundation
import ASACore

public enum CoreResultRenderMode: String, Codable, Sendable, Equatable {
    case text
    case json
}

public struct CoreResultRenderer: Sendable {
    public init() {}

    public func render(_ result: CoreResult, mode: CoreResultRenderMode) throws -> String {
        switch mode {
        case .text:
            return renderText(result)
        case .json:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return String(data: try encoder.encode(RenderedCoreResult(result)), encoding: .utf8) ?? "{}"
        }
    }

    private func renderText(_ result: CoreResult) -> String {
        var lines = ["run_id: \(result.runID)", "phase: \(result.state.phase.rawValue)"]
        if let failure = result.state.failure {
            lines.append("error: \(failure.message)")
        }
        if !result.rendered.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append(result.rendered)
        }
        if !result.journalPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("journal: \(result.journalPath)")
        }
        return lines.joined(separator: "\n")
    }
}

public struct RenderedCoreResult: Codable, Sendable, Equatable {
    public var runID: String
    public var phase: String
    public var output: String
    public var journalPath: String
    public var verificationPassed: Bool?
    public var error: Failure?

    public init(_ result: CoreResult) {
        self.runID = result.runID
        self.phase = result.state.phase.rawValue
        self.output = result.rendered
        self.journalPath = result.journalPath
        self.verificationPassed = result.state.verification?.passed
        self.error = result.state.failure
    }

    private enum CodingKeys: String, CodingKey {
        case runID = "run_id"
        case phase
        case output
        case journalPath = "journal_path"
        case verificationPassed = "verification_passed"
        case error
    }
}
