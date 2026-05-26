import soaKit
import Foundation

public enum CLITextRenderer {
    public static func renderAuthStatus(_ state: AuthState) -> String {
        let lastRefresh = state.lastRefresh.map(rfc3339) ?? "none"
        let accountID = state.accountID ?? "none"
        return [
            "auth_path=\(state.authPath)",
            "path_source=\(state.pathSource.rawValue)",
            "credential_shape=\(state.credentialShape.rawValue)",
            "readiness=\(state.readiness.rawValue)",
            "transport=\(state.transportKind?.rawValue ?? "none")",
            "has_openai_api_key=\(state.hasOpenAIAPIKey)",
            "has_refresh_token=\(state.hasRefreshToken)",
            "account_id=\(accountID)",
            "last_refresh=\(lastRefresh)",
            "remediation_hint=\(state.remediationHint)",
        ].joined(separator: "\n")
    }

    public static func renderAuthRefresh(_ outcome: AuthRefreshOutcome) -> String {
        var lines = renderAuthStatus(outcome.authState).components(separatedBy: "\n")
        lines.append("persisted_to=\(outcome.persistedTo ?? "none")")
        return lines.joined(separator: "\n")
    }

    public static func renderError(_ error: Error) -> String {
        if let providerError = error as? SoaError {
            return [
                providerError.message,
                "category=\(providerError.category.rawValue)",
                "remediation_hint=\(providerError.remediationHint)",
            ].joined(separator: "\n")
        }
        return String(describing: error)
    }

    public static func usage(executableName: String) -> String {
        """
        Usage:
          \(executableName) [--api-key] [--auth-path PATH] [--auth-home PATH]
                            [--provider NAME] [--base-url URL] [--issuer URL] [--default-model MODEL]
                            [--default-effort EFFORT] [--client-version VERSION] <command>

        Commands:
          send <prompt> [--model MODEL] [--effort EFFORT]
          models list
          auth status
          auth refresh
          provider-status [--json]

        Rules:
          no --api-key flag => ChatGPT backend transport
          --api-key => OpenAI API transport using auth.json OPENAI_API_KEY/api_key
          default auth source => CODEX_HOME/auth.json or macOS ~/.codex/auth.json
          auth refresh => macOS-class file-backed ChatGPT auth only
        """
    }

    public static func renderProviderStatus(_ status: ProviderStatus) -> String {
        var lines = [
            "provider=\(status.provider)",
            "ready=\(status.ready)",
            "transport=\(status.transport)",
            "base_url=\(status.baseURL)",
            "default_model=\(status.defaultModel)",
            "reasoning_effort=\(status.defaultEffort)"
        ]
        if !status.authPath.isEmpty {
            lines.append("auth_path=\(status.authPath)")
        }
        if !status.pathSource.isEmpty {
            lines.append("path_source=\(status.pathSource)")
        }
        if !status.credentialShape.isEmpty {
            lines.append("credential_shape=\(status.credentialShape)")
        }
        if !status.readiness.isEmpty {
            lines.append("readiness=\(status.readiness)")
        }
        if !status.remediationHint.isEmpty {
            lines.append("remediation_hint=\(status.remediationHint)")
        }
        return lines.joined(separator: "\n")
    }

    private static func rfc3339(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}

public struct ProviderStatus: Codable, Sendable, Equatable {
    public var provider: String
    public var ready: Bool
    public var transport: String
    public var baseURL: String
    public var defaultModel: String
    public var defaultEffort: String
    public var authPath: String
    public var pathSource: String
    public var credentialShape: String
    public var readiness: String
    public var remediationHint: String

    public init(
        provider: String,
        ready: Bool,
        transport: String,
        baseURL: String,
        defaultModel: String = "",
        defaultEffort: String = "",
        authPath: String = "",
        pathSource: String = "",
        credentialShape: String = "",
        readiness: String = "",
        remediationHint: String = ""
    ) {
        self.provider = provider
        self.ready = ready
        self.transport = transport
        self.baseURL = baseURL
        self.defaultModel = defaultModel
        self.defaultEffort = defaultEffort
        self.authPath = authPath
        self.pathSource = pathSource
        self.credentialShape = credentialShape
        self.readiness = readiness
        self.remediationHint = remediationHint
    }
}
