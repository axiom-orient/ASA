import Foundation
import ASACore
import ASAAdapters

package func skillPluginRoot(from raw: String) throws -> SkillPluginRoot {
    let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if clean.isEmpty {
        throw Failure(code: "invalid_cli_option", message: "--skill-plugin-root requires DIR or NAME=DIR")
    }
    let parts = clean.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
    if parts.count == 1 {
        let root = URL(fileURLWithPath: clean)
        return SkillPluginRoot(
            name: "",
            skillRoot: root.appendingPathComponent("skills", isDirectory: true),
            commandRoot: root.appendingPathComponent("commands", isDirectory: true),
            root: root
        )
    }
    let name = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
    let path = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, !path.isEmpty else {
        throw Failure(code: "invalid_cli_option", message: "--skill-plugin-root requires DIR or NAME=DIR")
    }
    let root = URL(fileURLWithPath: path)
    return SkillPluginRoot(
        name: name,
        skillRoot: root.appendingPathComponent("skills", isDirectory: true),
        commandRoot: root.appendingPathComponent("commands", isDirectory: true),
        root: root
    )
}

package func positiveInt(after option: String, args: [String], index: inout Int) throws -> Int {
    let raw = try value(after: option, args: args, index: &index)
    guard let parsed = Int(raw), parsed > 0 else {
        throw Failure(code: "invalid_cli_option", message: "\(option) requires a positive integer")
    }
    return parsed
}

package func positiveOrZeroInt(after option: String, args: [String], index: inout Int) throws -> Int {
    let raw = try value(after: option, args: args, index: &index)
    guard let parsed = Int(raw), parsed >= 0 else {
        throw Failure(code: "invalid_cli_option", message: "\(option) requires a non-negative integer")
    }
    return parsed
}

package func value(after option: String, args: [String], index: inout Int) throws -> String {
    let next = index + 1
    if next >= args.count {
        throw Failure(code: "invalid_cli_option", message: "\(option) requires a value")
    }
    index += 2
    return args[next]
}
