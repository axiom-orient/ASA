import Foundation
import ASACore

public struct HTTPWebPortConfig: Sendable, Equatable {
    public var searchEndpoint: URL?
    public var maxBytes: Int
    public var maxSearchLimit: Int
    public var timeoutMilliseconds: Int
    public var maxRedirects: Int

    public init(searchEndpoint: URL? = nil, maxBytes: Int = 128 * 1024, maxSearchLimit: Int = 10, timeoutMilliseconds: Int = 0, maxRedirects: Int = 5) {
        self.searchEndpoint = searchEndpoint
        self.maxBytes = max(1, maxBytes)
        self.maxSearchLimit = max(1, maxSearchLimit)
        self.timeoutMilliseconds = max(0, timeoutMilliseconds)
        self.maxRedirects = max(0, maxRedirects)
    }
}

public struct HTTPWebPort: TaskWebPort {
    private let config: HTTPWebPortConfig
    private let transport: any HTTPTransport

    public init(config: HTTPWebPortConfig = HTTPWebPortConfig(), transport: any HTTPTransport = URLSessionHTTPTransport()) {
        self.config = config
        self.transport = transport
    }

    public func fetch(_ command: WebFetchCommand) async throws -> [String] {
        let url = try validatedExternalURL(command.url)
        let response = try await fetchResponse(url: url)
        if isBlockedResponse(response) {
            if let fallback = try await blockedPageFallback(for: url) { return fallback }
            throw Failure(code: "web_blocked", message: "web fetch returned blocked content")
        }
        guard (200..<300).contains(response.statusCode) else {
            if let fallback = try await blockedPageFallback(for: url), response.statusCode == 403 || response.statusCode == 429 || response.statusCode == 451 { return fallback }
            throw Failure(code: "web_http_error", message: "web fetch returned HTTP \(response.statusCode)")
        }
        return ["web_fetch url=\(url.absoluteString)\n" + boundedText(response.body)]
    }

    public func search(_ command: WebSearchCommand) async throws -> [String] {
        guard let endpoint = config.searchEndpoint else {
            throw Failure(code: "web_search_unavailable", message: "web search is not configured")
        }
        let query = command.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty { throw Failure(code: "invalid_web_search", message: "web_search query is required") }
        var components = URLComponents(url: try validatedExternalURL(endpoint.absoluteString), resolvingAgainstBaseURL: false)
        var items = components?.queryItems ?? []
        items.append(URLQueryItem(name: "q", value: query))
        items.append(URLQueryItem(name: "limit", value: String(clampedLimit(command.limit))))
        components?.queryItems = items
        guard let url = components?.url else {
            throw Failure(code: "invalid_web_search", message: "invalid search endpoint")
        }
        let response = try await transport.send(HTTPRequest(url: url, method: "GET", timeoutMilliseconds: config.timeoutMilliseconds))
        guard (200..<300).contains(response.statusCode) else {
            throw Failure(code: "web_http_error", message: "web search returned HTTP \(response.statusCode)")
        }
        let text = boundedText(response.body)
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
        return ["web_search query=\(query) url=\(url.absoluteString)\n" + text]
    }



    private func fetchResponse(url: URL) async throws -> HTTPResponse {
        try await fetchResponse(url: url, visited: [], redirectCount: 0)
    }

    private func fetchResponse(url: URL, visited: Set<String>, redirectCount: Int) async throws -> HTTPResponse {
        let response = try await transport.send(HTTPRequest(url: url, method: "GET", timeoutMilliseconds: config.timeoutMilliseconds))
        guard isRedirect(response.statusCode) else { return response }
        guard redirectCount < config.maxRedirects else {
            throw Failure(code: "web_redirect_loop", message: "web fetch exceeded redirect limit")
        }
        guard let location = header("location", in: response.headers)?.trimmingCharacters(in: .whitespacesAndNewlines), !location.isEmpty else {
            throw Failure(code: "web_redirect_missing_location", message: "web redirect response missing Location header")
        }
        guard let nextRaw = URL(string: location, relativeTo: url)?.absoluteString else {
            throw Failure(code: "invalid_redirect_url", message: "invalid redirect URL")
        }
        let nextURL = try validatedExternalURL(nextRaw)
        if visited.contains(nextURL.absoluteString) {
            throw Failure(code: "web_redirect_loop", message: "web fetch redirect loop detected")
        }
        var nextVisited = visited
        nextVisited.insert(url.absoluteString)
        return try await fetchResponse(url: nextURL, visited: nextVisited, redirectCount: redirectCount + 1)
    }

    private func isRedirect(_ statusCode: Int) -> Bool {
        statusCode == 301 || statusCode == 302 || statusCode == 303 || statusCode == 307 || statusCode == 308
    }

    private func isBlockedResponse(_ response: HTTPResponse) -> Bool {
        if response.statusCode == 403 || response.statusCode == 429 || response.statusCode == 451 { return true }
        let text = String(decoding: response.body.prefix(min(response.body.count, 4096)), as: UTF8.self).lowercased()
        return text.contains("access denied") || text.contains("request blocked") || text.contains("captcha")
    }

    private func blockedPageFallback(for url: URL) async throws -> [String]? {
        guard config.searchEndpoint != nil else { return nil }
        let fallback = try await search(WebSearchCommand(query: url.absoluteString, limit: min(3, config.maxSearchLimit), key: "web-fallback"))
        if fallback.isEmpty { return ["web_fetch_fallback url=\(url.absoluteString)\nno search results"] }
        return fallback.map { "web_fetch_fallback url=\(url.absoluteString)\n" + $0 }
    }

    private func header(_ name: String, in headers: [String: String]) -> String? {
        for key in headers.keys where key.caseInsensitiveCompare(name) == .orderedSame {
            return headers[key]
        }
        return nil
    }

    private func clampedLimit(_ raw: Int) -> Int {
        if raw <= 0 { return min(5, config.maxSearchLimit) }
        return min(raw, config.maxSearchLimit)
    }

    private func boundedText(_ body: Data) -> String {
        let clipped = body.count > config.maxBytes ? body.prefix(config.maxBytes) : body[...]
        let text = String(decoding: clipped, as: UTF8.self)
            .replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return body.count > config.maxBytes ? text + "\n[truncated]" : text
    }

    private func validatedExternalURL(_ raw: String) throws -> URL {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: value), let scheme = url.scheme?.lowercased() else {
            throw Failure(code: "invalid_url", message: "invalid url")
        }
        guard scheme == "http" || scheme == "https" else {
            throw Failure(code: "unsupported_url_scheme", message: "unsupported url scheme \"\(scheme)\"")
        }
        guard let host = url.host, !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Failure(code: "invalid_url", message: "url host is required")
        }
        if isPrivateOrLocalHost(host) {
            throw Failure(code: "private_web_target", message: "private or local web targets are not allowed")
        }
        return url
    }

    private func isPrivateOrLocalHost(_ host: String) -> Bool {
        let lower = host.lowercased()
        if lower == "localhost" || lower.hasSuffix(".localhost") || lower.hasSuffix(".local") { return true }
        if lower == "::1" || lower == "0.0.0.0" { return true }
        if lower.hasPrefix("fc") || lower.hasPrefix("fd") || lower.hasPrefix("fe80:") { return true }
        let parts = lower.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        if parts[0] == 10 || parts[0] == 127 || parts[0] == 169 && parts[1] == 254 { return true }
        if parts[0] == 192 && parts[1] == 168 { return true }
        if parts[0] == 172 && (16...31).contains(parts[1]) { return true }
        return false
    }
}
