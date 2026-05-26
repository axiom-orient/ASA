import soaKit
import Foundation

public struct ProviderConfigurationOverrides: Sendable, Equatable {
    public var authPath: String?
    public var authHome: String?
    public var responsesBaseURL: String?
    public var defaultModel: String?
    public var defaultReasoningEffort: ReasoningEffort?
    public var authIssuerURL: String?
    public var clientVersion: String?

    public init(
        authPath: String? = nil,
        authHome: String? = nil,
        responsesBaseURL: String? = nil,
        defaultModel: String? = nil,
        defaultReasoningEffort: ReasoningEffort? = nil,
        authIssuerURL: String? = nil,
        clientVersion: String? = nil
    ) {
        self.authPath = authPath
        self.authHome = authHome
        self.responsesBaseURL = responsesBaseURL
        self.defaultModel = defaultModel
        self.defaultReasoningEffort = defaultReasoningEffort
        self.authIssuerURL = authIssuerURL
        self.clientVersion = clientVersion
    }

    func applying(transport: ResponsesTransportKind) -> SoaConfiguration {
        SoaConfiguration(
            authPath: authPath,
            authHome: authHome,
            preferredTransportKind: transport,
            defaultModel: defaultModel,
            defaultReasoningEffort: defaultReasoningEffort,
            responsesBaseURL: responsesBaseURL,
            authIssuerURL: authIssuerURL,
            clientVersion: clientVersion
        )
    }
}

public enum CLICommand: Sendable, Equatable {
    case send(prompt: String, model: String?, effort: String?)
    case modelsList
    case authStatus
    case authRefresh
    case providerStatus(json: Bool)
}

public struct CLIInvocation: Sendable, Equatable {
    public var executableName: String
    public var useAPIKeyTransport: Bool
    public var providerName: String
    public var configuration: ProviderConfigurationOverrides
    public var command: CLICommand

    public init(
        executableName: String,
        useAPIKeyTransport: Bool,
        providerName: String = "",
        configuration: ProviderConfigurationOverrides,
        command: CLICommand
    ) {
        self.executableName = executableName
        self.useAPIKeyTransport = useAPIKeyTransport
        self.providerName = providerName
        self.configuration = configuration
        self.command = command
    }
}

public struct CLIResult: Sendable, Equatable {
    public var exitCode: Int32
    public var stdout: String
    public var stderr: String

    public init(exitCode: Int32, stdout: String = "", stderr: String = "") {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}
