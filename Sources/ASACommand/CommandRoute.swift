import Foundation
import ASACore

package enum CommandRoute {
    case help(String)
    case provider
    case run(RunOptions)

    package static func parse(_ rawArgs: [String]) throws -> CommandRoute {
        let args = rawArgs.count > 1 ? Array(rawArgs[1...]) : []
        let executable = rawArgs.first ?? "asa"
        if args.isEmpty {
            return .help(UsageRenderer.usage(executableName: executable))
        }
        let global = try GlobalProviderArgumentParser.parse(args)
        if global.helpRequested {
            return .help(UsageRenderer.usage(executableName: executable))
        }
        guard global.commandIndex < args.count else {
            return .help(UsageRenderer.usage(executableName: executable))
        }
        switch args[global.commandIndex] {
        case "run":
            return .run(try RunArgumentParser.parse(
                args: args,
                commandIndex: global.commandIndex,
                provider: global
            ))
        case "send", "models", "auth", "provider-status":
            return .provider
        default:
            throw Failure(code: "invalid_cli_command", message: "unknown command \(args[global.commandIndex])")
        }
    }
}

