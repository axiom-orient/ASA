import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
import ASACore
import ASAApplication
import ASASoaCLIKit

@main
struct ASACommand {
    static func main() async {
        do {
            let rawArgs = CommandLine.arguments
            let route = try CommandRoute.parse(rawArgs)
            switch route {
            case .help(let usage):
                print(usage)
            case .provider:
                let result = await CLIApplication().run(arguments: rawArgs)
                if !result.stdout.isEmpty {
                    FileHandle.standardOutput.write(Data(result.stdout.utf8))
                }
                if !result.stderr.isEmpty {
                    FileHandle.standardError.write(Data(result.stderr.utf8))
                }
                exit(result.exitCode)
            case .run(let options):
                if options.skillList {
                    print(try options.skillListText())
                    break
                }
                let result = try await options.run()
                print(try CoreResultRenderer().render(result, mode: options.json ? .json : .text))
                if result.state.phase == TaskPhase.failed {
                    exit(1)
                }
            }
        } catch {
            let message = "asa: \(error.localizedDescription)\n"
            FileHandle.standardError.write(Data(message.utf8))
            exit(2)
        }
    }
}
