import Foundation
import ASACore
import ASAAdapters

package enum RunArgumentParser {
    package static func parse(args: [String], commandIndex: Int, provider: ParsedGlobalProviderOptions) throws -> RunOptions {
        var options = RunOptions(provider: provider)
        var index = commandIndex + 1
        var positional: [String] = []
        while index < args.count {
            let arg = args[index]
            if try !apply(arg, args: args, index: &index, options: &options) {
                if arg.hasPrefix("-") {
                    throw Failure(code: "invalid_cli_option", message: "unknown option \(arg)")
                }
                positional.append(arg)
                index += 1
            }
        }
        return try finalize(options: options, positional: positional)
    }

    private static func finalize(options parsedOptions: RunOptions, positional parsedPositional: [String]) throws -> RunOptions {
        var options = parsedOptions
        var positional = parsedPositional
        if let selector = try? SkillInventory.extractDirectInvocationArgs(positional), let direct = selector.selector {
            if !options.skills.contains(direct) {
                options.skills.append(direct)
            }
            positional = selector.remaining
        }
        if options.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            options.text = positional.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if options.text.isEmpty && !options.skillList {
            throw Failure(code: "invalid_cli_request", message: "task text is required")
        }
        return options
    }

    private static func apply(_ arg: String, args: [String], index: inout Int, options: inout RunOptions) throws -> Bool {
        switch arg {
        case "--help", "-h":
            throw Failure(code: "invalid_cli_request", message: UsageRenderer.runUsage)
        case "--json":
            options.json = true
            index += 1
        case "--skill-list":
            options.skillList = true
            index += 1
        case "--web":
            options.webEnabled = true
            index += 1
        case "--run-id":
            options.runID = try value(after: arg, args: args, index: &index)
        case "--root":
            options.taskRoot = URL(fileURLWithPath: try value(after: arg, args: args, index: &index))
        case "--journal-root":
            options.journalRoot = URL(fileURLWithPath: try value(after: arg, args: args, index: &index))
        case "--effect-root":
            options.effectRoot = URL(fileURLWithPath: try value(after: arg, args: args, index: &index))
        case "--model":
            options.modelOverride = try value(after: arg, args: args, index: &index)
        case "--effort":
            options.effortOverride = try value(after: arg, args: args, index: &index)
        case "--web-search-endpoint", "--search-endpoint":
            let value = try value(after: arg, args: args, index: &index)
            guard let url = URL(string: value) else {
                throw Failure(code: "invalid_cli_option", message: "--search-endpoint requires a URL")
            }
            options.searchEndpoint = url
        case "--web-timeout-ms":
            options.webTimeoutMilliseconds = try positiveOrZeroInt(after: arg, args: args, index: &index)
        case "--web-max-bytes":
            options.webMaxBytes = try positiveInt(after: arg, args: args, index: &index)
        case "--web-search-limit":
            options.webSearchLimit = try positiveInt(after: arg, args: args, index: &index)
        case "--skill-root", "--skill-dir":
            options.skillRoot = URL(fileURLWithPath: try value(after: arg, args: args, index: &index))
        case "--command-root", "--skill-command-dir":
            options.commandRoot = URL(fileURLWithPath: try value(after: arg, args: args, index: &index))
        case "--skill":
            options.skills.append(try value(after: arg, args: args, index: &index))
        case "--skill-args":
            options.skillArguments = try value(after: arg, args: args, index: &index)
        case "--skill-max-bytes":
            options.skillMaxBytes = try positiveInt(after: arg, args: args, index: &index)
        case "--skill-max-rendered-bytes":
            options.skillMaxRenderedBytes = try positiveInt(after: arg, args: args, index: &index)
        case "--skill-max-lines":
            options.skillMaxLines = try positiveInt(after: arg, args: args, index: &index)
        case "--skill-plugin-root", "--skill-plugin":
            options.skillPluginRoots.append(try skillPluginRoot(from: value(after: arg, args: args, index: &index)))
        case "--hook-root":
            options.hookRoots.append(URL(fileURLWithPath: try value(after: arg, args: args, index: &index)))
        case "--enable-shell-hooks":
            options.enableShellHooks = true
            index += 1
        case "--enable-http-hooks":
            options.enableHTTPHooks = true
            index += 1
        case "--enable-model-hooks":
            options.enableModelHooks = true
            index += 1
        case "--hook-shell-allow":
            options.hookShellAllow.append(try value(after: arg, args: args, index: &index))
        case "--hook-timeout-ms":
            options.hookTimeoutMilliseconds = try positiveInt(after: arg, args: args, index: &index)
        case "--hook-max-output-bytes":
            options.hookMaxOutputBytes = try positiveInt(after: arg, args: args, index: &index)
        case "--text":
            options.text = try value(after: arg, args: args, index: &index)
        default:
            return false
        }
        return true
    }
}
