import Foundation
import ASACore
import ASARuntime
import ASAApplication
import ASAAdapters
import ASALocalAdapters
import soaKit

public struct ASAClient: Sendable {
    public struct Configuration: Sendable, Equatable {
        public var provider: Provider
        public var taskRoot: String
        public var journalRoot: URL
        public var effectRoot: URL
        public var searchEndpoint: URL?
        public var webEnabled: Bool
        public var webMaxBytes: Int
        public var webSearchLimit: Int
        public var webTimeoutMilliseconds: Int

        public init(
            provider: Provider = .deterministic,
            taskRoot: String = FileManager.default.currentDirectoryPath,
            journalRoot: URL = FileManager.default.temporaryDirectory.appendingPathComponent("asa-journals"),
            effectRoot: URL = FileManager.default.temporaryDirectory.appendingPathComponent("asa-effects"),
            searchEndpoint: URL? = nil,
            webEnabled: Bool = false,
            webMaxBytes: Int = 128 * 1024,
            webSearchLimit: Int = 10,
            webTimeoutMilliseconds: Int = 0
        ) {
            self.provider = provider
            self.taskRoot = taskRoot
            self.journalRoot = journalRoot
            self.effectRoot = effectRoot
            self.searchEndpoint = searchEndpoint
            self.webEnabled = webEnabled
            self.webMaxBytes = webMaxBytes
            self.webSearchLimit = webSearchLimit
            self.webTimeoutMilliseconds = webTimeoutMilliseconds
        }
    }

    public enum Provider: Sendable, Equatable {
        case deterministic
        case chatgpt(authPath: String = "", authHome: String = "", defaultModel: String = "", defaultReasoningEffort: String = "", authIssuerURL: String = "", clientVersion: String = "")
        case openai(authPath: String = "", authHome: String = "", baseURL: String = "", defaultModel: String = "", defaultReasoningEffort: String = "")
        case apixy(authPath: String = "", authHome: String = "", baseURL: String = "", defaultModel: String = "", defaultReasoningEffort: String = "")
    }

    public struct Result: Sendable, Equatable {
        public var runID: String
        public var output: String
        public var phase: String
        public var verificationPassed: Bool
        public var journalPath: String

        public init(runID: String, output: String, phase: String, verificationPassed: Bool, journalPath: String) {
            self.runID = runID
            self.output = output
            self.phase = phase
            self.verificationPassed = verificationPassed
            self.journalPath = journalPath
        }
    }

    private let configuration: Configuration

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    public func run(text: String, runID: String = "") async throws -> Result {
        let clock = SystemTaskClock()
        let model = try modelPort(for: configuration.provider)
        let web: any TaskWebPort = configuration.webEnabled
            ? HTTPWebPort(config: HTTPWebPortConfig(
                searchEndpoint: configuration.searchEndpoint,
                maxBytes: configuration.webMaxBytes,
                maxSearchLimit: configuration.webSearchLimit,
                timeoutMilliseconds: configuration.webTimeoutMilliseconds
            ))
            : DisabledWebPort()
        let service = try CoreService(config: CoreServiceConfig(
            journal: JSONLTaskJournalStore(root: configuration.journalRoot, clock: clock),
            effects: JSONTaskEffectStore(root: configuration.effectRoot, clock: clock),
            identifiers: SequentialTaskIdentifier(runPrefix: "run", effectPrefix: "effect"),
            interpreter: TaskCommandInterpreter(ports: TaskCommandPorts(
                model: model,
                file: LocalFilePort(taskRoot: configuration.taskRoot),
                evidence: LocalEvidencePort(taskRoot: configuration.taskRoot),
                web: web
            ))
        ))
        let result = try await service.run(CoreRequest(runID: runID, text: text, taskRoot: configuration.taskRoot))
        return Result(
            runID: result.runID,
            output: result.rendered,
            phase: result.state.phase.rawValue,
            verificationPassed: result.state.verification?.passed == true,
            journalPath: result.journalPath
        )
    }

    private func modelPort(for provider: Provider) throws -> any TaskModelPort {
        switch provider {
        case .deterministic:
            return DeterministicModelPort()
        case .chatgpt(let authPath, let authHome, let defaultModel, let defaultReasoningEffort, let authIssuerURL, let clientVersion):
            return ASASoaModelPort(config: ASASoaModelConfig(
                authPath: authPath,
                authHome: authHome,
                preferredTransportKind: .chatGPTBackend,
                responsesBaseURL: "",
                defaultModel: defaultModel,
                defaultReasoningEffort: defaultReasoningEffort,
                authIssuerURL: authIssuerURL,
                clientVersion: clientVersion
            ))
        case .openai(let authPath, let authHome, let baseURL, let defaultModel, let defaultReasoningEffort):
            return ASASoaModelPort(config: ASASoaModelConfig(
                authPath: authPath,
                authHome: authHome,
                preferredTransportKind: .openAIAPI,
                responsesBaseURL: baseURL,
                defaultModel: defaultModel,
                defaultReasoningEffort: defaultReasoningEffort,
                authIssuerURL: ""
            ))
        case .apixy(let authPath, let authHome, let baseURL, let defaultModel, let defaultReasoningEffort):
            return ASASoaModelPort(config: ASASoaModelConfig(
                authPath: authPath,
                authHome: authHome,
                preferredTransportKind: .openAIAPI,
                responsesBaseURL: baseURL,
                defaultModel: defaultModel,
                defaultReasoningEffort: defaultReasoningEffort,
                authIssuerURL: ""
            ))
        }
    }
}
