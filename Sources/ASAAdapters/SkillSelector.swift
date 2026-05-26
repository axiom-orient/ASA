import Foundation
import ASACore

struct SkillSelector: Sendable, Equatable {
    var displayName: String
    var plugin: String?
    var localName: String

    init(_ raw: String) throws {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("/") || value.hasPrefix("$") { value.removeFirst() }
        if value.isEmpty || value.contains("/") || value.contains("\\") {
            throw Failure(code: "invalid_skill_selector", message: "skill selector must be a skill name or plugin:skill-name")
        }
        if let separator = value.firstIndex(of: ":") {
            let plugin = String(value[..<separator])
            let local = String(value[value.index(after: separator)...])
            guard Self.isValidStandardName(plugin), Self.isValidStandardName(local) else {
                throw Failure(code: "invalid_skill_selector", message: "invalid plugin skill selector \"\(raw)\"")
            }
            self.plugin = plugin
            self.localName = local
            self.displayName = plugin + ":" + local
        } else {
            guard Self.isValidStandardName(value) else {
                throw Failure(code: "invalid_skill_selector", message: "invalid skill selector \"\(raw)\"")
            }
            self.plugin = nil
            self.localName = value
            self.displayName = value
        }
    }

    private static let standardNameRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"^[a-z0-9](?:[a-z0-9-]{0,62}[a-z0-9])?$"#
    )

    static func isValidStandardName(_ name: String) -> Bool {
        guard let regex = standardNameRegex, !name.contains("--") else { return false }
        return regex.firstMatch(in: name, range: NSRange(name.startIndex..<name.endIndex, in: name)) != nil
    }
}
