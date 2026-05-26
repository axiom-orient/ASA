import soaKit
import Foundation

public struct CLIApplication {
    public init() {}

    public func run(arguments: [String]) async -> CLIResult {
        do {
            let invocation = try CLIParser().parse(arguments: arguments)
            let stdout = try await execute(invocation: invocation)
            return CLIResult(exitCode: 0, stdout: stdout)
        } catch let signal as CLIParseSignal {
            switch signal {
            case .help(let text):
                return CLIResult(exitCode: 0, stdout: text + "\n")
            case .failure(let text):
                return CLIResult(exitCode: 1, stderr: text + "\n")
            }
        } catch {
            return CLIResult(exitCode: 1, stderr: CLITextRenderer.renderError(error) + "\n")
        }
    }

    private func execute(invocation: CLIInvocation) async throws -> String {
        let provider = normalizedProviderName(invocation)
        if case .providerStatus(let json) = invocation.command {
            let status = try await providerStatus(invocation: invocation, provider: provider)
            if json {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                return String(decoding: try encoder.encode(status), as: UTF8.self) + "\n"
            }
            return CLITextRenderer.renderProviderStatus(status) + "\n"
        }

        guard provider != "deterministic" else {
            throw CLIParseSignal.failure("provider deterministic is only supported for asa run")
        }

        let transport: ResponsesTransportKind = (provider == "openai" || provider == "apixy" || invocation.useAPIKeyTransport) ? .openAIAPI : .chatGPTBackend
        let configuration = invocation.configuration.applying(transport: transport)
        let client = try SoaClient(configuration: configuration)

        switch invocation.command {
        case let .send(prompt, model, effort):
            var request = ResponsesRequest(prompt)
            if let model { request = request.withModel(model) }
            if let effort { request = try request.tryWithReasoningEffort(choice: effort) }
            let response = try await client.createResponse(request)
            if let outputText = response.outputText {
                return outputText + "\n"
            }
            return try response.body.prettyPrinted() + "\n"

        case .modelsList:
            let models = try await client.listModels()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(models)
            return String(decoding: data, as: UTF8.self) + "\n"

        case .authStatus:
            let state = try await client.authState()
            return CLITextRenderer.renderAuthStatus(state) + "\n"

        case .authRefresh:
            if invocation.useAPIKeyTransport {
                throw CLIParseSignal.failure("--api-key cannot be used with auth refresh")
            }
            let outcome = try await client.refreshAuth()
            return CLITextRenderer.renderAuthRefresh(outcome) + "\n"
        case .providerStatus:
            return ""
        }
    }

    private func normalizedProviderName(_ invocation: CLIInvocation) -> String {
        let raw = invocation.providerName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if raw.isEmpty {
            return invocation.useAPIKeyTransport ? "openai" : "chatgpt"
        }
        return raw
    }

    private func providerStatus(invocation: CLIInvocation, provider: String) async throws -> ProviderStatus {
        if provider == "deterministic" {
            return ProviderStatus(provider: provider, ready: true, transport: "deterministic", baseURL: "", defaultModel: invocation.configuration.defaultModel ?? "", defaultEffort: invocation.configuration.defaultReasoningEffort?.apiString ?? "")
        }
        let transport: ResponsesTransportKind = (provider == "openai" || provider == "apixy" || invocation.useAPIKeyTransport) ? .openAIAPI : .chatGPTBackend
        let configuration = invocation.configuration.applying(transport: transport)
        let client = try SoaClient(configuration: configuration)
        let state = try await client.authState()
        return ProviderStatus(
            provider: provider,
            ready: state.isReady,
            transport: transport.rawValue,
            baseURL: configuration.responsesBaseURL ?? "",
            defaultModel: configuration.defaultModel ?? "",
            defaultEffort: configuration.defaultReasoningEffort?.apiString ?? "",
            authPath: state.authPath,
            pathSource: state.pathSource.rawValue,
            credentialShape: state.credentialShape.rawValue,
            readiness: state.readiness.rawValue,
            remediationHint: state.remediationHint
        )
    }
}
