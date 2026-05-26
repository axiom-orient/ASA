import Foundation
import ASACore

public struct DisabledWebPort: TaskWebPort {
    public init() {}

    public func fetch(_ command: WebFetchCommand) async throws -> [String] {
        throw Failure(code: "web_fetch_unavailable", message: "web fetch is not configured")
    }

    public func search(_ command: WebSearchCommand) async throws -> [String] {
        throw Failure(code: "web_search_unavailable", message: "web search is not configured")
    }
}
