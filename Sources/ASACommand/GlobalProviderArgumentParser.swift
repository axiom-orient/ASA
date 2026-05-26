import Foundation
import ASACore
import ASASoaCLIKit
import soaKit

package struct ParsedGlobalProviderOptions: Sendable, Equatable {
    package var useAPIKeyTransport: Bool = false
    package var providerName: String = ""
    package var configuration = ProviderConfigurationOverrides()
    package var commandIndex: Int = 0
    package var helpRequested: Bool = false
}

package enum GlobalProviderArgumentParser {
    package static func parse(_ args: [String]) throws -> ParsedGlobalProviderOptions {
        var output = ParsedGlobalProviderOptions()
        var index = 0
        while index < args.count {
            let arg = args[index]
            guard isGlobalOptionCandidate(arg) else { break }
            guard try apply(arg, args: args, index: &index, output: &output) else { break }
        }
        output.commandIndex = index
        return output
    }

    private static func isGlobalOptionCandidate(_ arg: String) -> Bool {
        arg.hasPrefix("--") || arg == "-h"
    }

    private static func apply(_ arg: String, args: [String], index: inout Int, output: inout ParsedGlobalProviderOptions) throws -> Bool {
        switch arg {
        case "--help", "-h":
            output.helpRequested = true
            index += 1
        case "--api-key":
            output.useAPIKeyTransport = true
            index += 1
        case "--provider":
            output.providerName = try value(after: arg, args: args, index: &index)
        case "--auth-path":
            output.configuration.authPath = try value(after: arg, args: args, index: &index)
        case "--auth-home":
            output.configuration.authHome = try value(after: arg, args: args, index: &index)
        case "--base-url":
            output.configuration.responsesBaseURL = try value(after: arg, args: args, index: &index)
        case "--default-model":
            output.configuration.defaultModel = try value(after: arg, args: args, index: &index)
        case "--default-effort":
            let raw = try value(after: arg, args: args, index: &index)
            output.configuration.defaultReasoningEffort = ReasoningEffort.parseChoice(raw) ?? .raw(raw)
        case "--issuer":
            output.configuration.authIssuerURL = try value(after: arg, args: args, index: &index)
        case "--client-version":
            output.configuration.clientVersion = try value(after: arg, args: args, index: &index)
        default:
            return false
        }
        return true
    }
}
