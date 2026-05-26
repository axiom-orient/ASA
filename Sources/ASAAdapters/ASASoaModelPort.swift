import Foundation
import ASACore
import soaKit

public struct ASASoaModelConfig: Sendable, Equatable {
    public var authPath: String
    public var authHome: String
    public var preferredTransportKind: ResponsesTransportKind
    public var responsesBaseURL: String
    public var defaultModel: String
    public var defaultReasoningEffort: String
    public var authIssuerURL: String
    public var clientVersion: String
    public var maxResponseBytes: Int
    public var maxPromptBytes: Int

    public init(
        authPath: String = "",
        authHome: String = "",
        preferredTransportKind: ResponsesTransportKind = .chatGPTBackend,
        responsesBaseURL: String = "",
        defaultModel: String = "",
        defaultReasoningEffort: String = "",
        authIssuerURL: String = "",
        clientVersion: String = "",
        maxResponseBytes: Int = 8 * 1024 * 1024,
        maxPromptBytes: Int = 256 * 1024
    ) {
        self.authPath = authPath.trimmingCharacters(in: .whitespacesAndNewlines)
        self.authHome = authHome.trimmingCharacters(in: .whitespacesAndNewlines)
        self.preferredTransportKind = preferredTransportKind
        self.responsesBaseURL = responsesBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.defaultModel = defaultModel.trimmingCharacters(in: .whitespacesAndNewlines)
        self.defaultReasoningEffort = defaultReasoningEffort.trimmingCharacters(in: .whitespacesAndNewlines)
        self.authIssuerURL = authIssuerURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.clientVersion = clientVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        self.maxResponseBytes = max(1, maxResponseBytes)
        self.maxPromptBytes = max(1, maxPromptBytes)
    }

}

public struct ASASoaModelPort: TaskModelPort {
    private let config: ASASoaModelConfig
    private let makeClient: @Sendable (ASASoaModelConfig) throws -> SoaClient
    private let requestBuilder: ASASoaRequestBuilder
    private let responseInterpreter = ASASoaResponseInterpreter()

    public init(config: ASASoaModelConfig) {
        self.config = config
        self.makeClient = defaultASASoaClient
        self.requestBuilder = ASASoaRequestBuilder(config: config)
    }

    public init(
        config: ASASoaModelConfig,
        makeClient: @escaping @Sendable (ASASoaModelConfig) throws -> SoaClient
    ) {
        self.config = config
        self.makeClient = makeClient
        self.requestBuilder = ASASoaRequestBuilder(config: config)
    }

    public func complete(_ command: ModelCommand) async throws -> ParsedModelOutput {
        do {
            let client = try makeClient(config)
            let request = try requestBuilder.request(for: command.input)
            let response = try await client.createResponse(request)
            let text = try responseInterpreter.outputText(from: response, maxBytes: config.maxResponseBytes)
            return try ActionParser.parseSingle(text)
        } catch let failure as Failure {
            throw failure
        } catch let error as SoaError {
            throw responseInterpreter.failure(from: error)
        } catch {
            throw Failure(code: "provider_command_failed", message: error.localizedDescription)
        }
    }
}

private struct ASASoaRequestBuilder: Sendable {
    private let config: ASASoaModelConfig
    private let compiler: PromptCompiler

    init(config: ASASoaModelConfig) {
        self.config = config
        self.compiler = PromptCompiler()
    }

    func request(for input: PromptInput) throws -> ResponsesRequest {
        var request = ResponsesRequest(boundedPrompt(compiler.compile(input)))
        if !config.defaultModel.isEmpty {
            request = request.withModel(config.defaultModel)
        }
        if !config.defaultReasoningEffort.isEmpty {
            request = try request.tryWithReasoningEffort(choice: config.defaultReasoningEffort)
        }
        return request
    }

    private func boundedPrompt(_ text: String) -> String {
        let data = Data(text.utf8)
        if data.count <= config.maxPromptBytes { return text }
        return String(decoding: data.prefix(config.maxPromptBytes), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            + "\n[prompt truncated: byte budget exceeded]"
    }
}

private struct ASASoaResponseInterpreter: Sendable {
    func outputText(from response: ResponsesResponse, maxBytes: Int) throws -> String {
        if let output = response.outputText?.trimmingCharacters(in: .whitespacesAndNewlines), !output.isEmpty {
            try ensureWithinLimit(output, maxBytes: maxBytes)
            return output
        }
        let fallback = try response.body.prettyPrinted().trimmingCharacters(in: .whitespacesAndNewlines)
        if fallback.isEmpty {
            throw Failure(code: "provider_output_missing", message: "provider response had no output text")
        }
        try ensureWithinLimit(fallback, maxBytes: maxBytes)
        return fallback
    }

    private func ensureWithinLimit(_ text: String, maxBytes: Int) throws {
        if Data(text.utf8).count > maxBytes {
            throw Failure(code: "provider_http_error", message: "provider response body exceeded \(maxBytes) bytes")
        }
    }

    func failure(from error: SoaError) -> Failure {
        let code: String
        switch error.category {
        case .authMissing, .credentialInsufficient:
            code = "provider_auth_missing"
        case .authMalformed, .authUnsupported, .authReadFailed:
            code = "provider_auth_invalid"
        case .authRefreshUnavailable, .authRefreshFailed:
            code = "provider_auth_refresh_failed"
        case .responsesRequestFailed:
            code = "provider_http_error"
        case .invalidConfiguration:
            code = "provider_configuration_invalid"
        case .operationInProgress:
            code = "provider_operation_in_progress"
        case .transport:
            code = "provider_transport_failed"
        case .reloginRequired, .reloginTimeout, .reloginDenied, .tokenExchangeFailed, .persistFailed:
            code = "provider_auth_refresh_failed"
        }
        return Failure(code: code, message: error.message)
    }
}

private func defaultASASoaClient(config: ASASoaModelConfig) throws -> SoaClient {
    let reasoning = config.defaultReasoningEffort.isEmpty
        ? nil
        : (ReasoningEffort.parseChoice(config.defaultReasoningEffort) ?? .raw(config.defaultReasoningEffort))
    return try SoaClient(configuration: SoaConfiguration(
        authPath: config.authPath.isEmpty ? nil : config.authPath,
        authHome: config.authHome.isEmpty ? nil : config.authHome,
        preferredTransportKind: config.preferredTransportKind,
        defaultModel: config.defaultModel.isEmpty ? nil : config.defaultModel,
        defaultReasoningEffort: reasoning,
        responsesBaseURL: config.responsesBaseURL.isEmpty ? nil : config.responsesBaseURL,
        authIssuerURL: config.authIssuerURL.isEmpty ? nil : config.authIssuerURL,
        clientVersion: config.clientVersion.isEmpty ? nil : config.clientVersion
    ))
}
