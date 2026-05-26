#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Foundation
import ASACore

public struct HTTPRequest: Sendable, Equatable {
    public var url: URL
    public var method: String
    public var headers: [String: String]
    public var body: Data
    public var timeoutMilliseconds: Int

    public init(url: URL, method: String = "POST", headers: [String: String] = [:], body: Data = Data(), timeoutMilliseconds: Int = 0) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.timeoutMilliseconds = max(0, timeoutMilliseconds)
    }
}

public struct HTTPResponse: Sendable, Equatable {
    public var statusCode: Int
    public var body: Data
    public var headers: [String: String]

    public init(statusCode: Int, body: Data, headers: [String: String] = [:]) {
        self.statusCode = statusCode
        self.body = body
        self.headers = headers
    }
}

public protocol HTTPTransport: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

public struct URLSessionHTTPTransport: HTTPTransport {
    public init() {}

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method
        if request.timeoutMilliseconds > 0 {
            urlRequest.timeoutInterval = TimeInterval(request.timeoutMilliseconds) / 1000.0
        }
        for (key, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: key)
        }
        urlRequest.httpBody = request.body
        let (data, response) = try await URLSession.shared.data(for: urlRequest)
        guard let http = response as? HTTPURLResponse else {
            throw Failure(code: "http_response_invalid", message: "response was not HTTP")
        }
        let headers = http.allHeaderFields.reduce(into: [String: String]()) { partial, pair in
            if let key = pair.key as? String { partial[key] = String(describing: pair.value) }
        }
        return HTTPResponse(statusCode: http.statusCode, body: data, headers: headers)
    }
}
