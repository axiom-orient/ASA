import Foundation
import ASAAdapters
import ASASoaCLIKit
import soaKit

package struct RunOptions: Sendable {
    package var runID: String = ""
    package var text: String = ""
    package var taskRoot: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    package var journalRoot: URL = FileManager.default.temporaryDirectory.appendingPathComponent("asa-journals")
    package var effectRoot: URL = FileManager.default.temporaryDirectory.appendingPathComponent("asa-effects")
    package var webEnabled: Bool = false
    package var searchEndpoint: URL?
    package var webMaxBytes: Int = 128 * 1024
    package var webSearchLimit: Int = 10
    package var webTimeoutMilliseconds: Int = 0
    package var skillRoot: URL?
    package var commandRoot: URL?
    package var skills: [String] = []
    package var skillList: Bool = false
    package var skillArguments: String?
    package var skillMaxBytes: Int = 64 * 1024
    package var skillMaxRenderedBytes: Int = 24 * 1024
    package var skillMaxLines: Int = 500
    package var skillPluginRoots: [SkillPluginRoot] = []
    package var hookRoots: [URL] = []
    package var enableShellHooks: Bool = false
    package var enableHTTPHooks: Bool = false
    package var enableModelHooks: Bool = false
    package var hookShellAllow: [String] = []
    package var hookTimeoutMilliseconds: Int = 30_000
    package var hookMaxOutputBytes: Int = 16 * 1024
    package var json: Bool = false
    package var modelOverride: String = ""
    package var effortOverride: String = ""
    package var provider: ParsedGlobalProviderOptions

    package var modelConfig: ASASoaModelConfig {
        return ASASoaModelConfig(
            authPath: provider.configuration.authPath ?? "",
            authHome: provider.configuration.authHome ?? "",
            preferredTransportKind: preferredTransportKind,
            responsesBaseURL: provider.configuration.responsesBaseURL ?? "",
            defaultModel: modelOverride.isEmpty ? (provider.configuration.defaultModel ?? "") : modelOverride,
            defaultReasoningEffort: effortOverride.isEmpty
                ? provider.configuration.defaultReasoningEffort?.apiString ?? ""
                : effortOverride,
            authIssuerURL: provider.configuration.authIssuerURL ?? "",
            clientVersion: provider.configuration.clientVersion ?? ""
        )
    }

    package var normalizedProviderName: String {
        let clean = provider.providerName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !clean.isEmpty { return clean }
        return provider.useAPIKeyTransport ? "openai" : "chatgpt"
    }

    private var preferredTransportKind: ResponsesTransportKind {
        (normalizedProviderName == "openai" || normalizedProviderName == "apixy" || provider.useAPIKeyTransport)
            ? .openAIAPI
            : .chatGPTBackend
    }
}
