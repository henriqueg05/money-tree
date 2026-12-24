import Foundation

/// Sends one request. The real one talks to Enable Banking, the self-check uses a fake.
protocol BankTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct RefusedAddress: Error {}

/// The only address the helper may reach.
enum BankGuard {
    static let host = "api.enablebanking.com"

    static func allows(_ url: URL?) -> Bool {
        guard let url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return false }
        return parts.scheme == "https"
            && parts.percentEncodedHost == host && url.host == host
            && (parts.port == nil || parts.port == 443)
            && parts.user == nil && parts.password == nil
    }
}

/// Refuses every redirect, so a reply can never send the request somewhere else.
final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class SessionTransport: BankTransport {
    let delegate = NoRedirects()
    let session: URLSession

    static var configuration: URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.urlCredentialStorage = nil
        c.timeoutIntervalForRequest = 60
        c.timeoutIntervalForResource = 120
        return c
    }

    init() { session = URLSession(configuration: Self.configuration, delegate: delegate, delegateQueue: nil) }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard BankGuard.allows(request.url) else { throw RefusedAddress() }
        let (data, response) = try await session.data(for: request, delegate: delegate)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}
