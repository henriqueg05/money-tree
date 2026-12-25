import Foundation

// How a helper reaches the one host it is allowed to. Nothing here keeps or logs anything.

/// Sends one request. The real one uses the network, the self-checks use a fake.
public protocol SafeTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct RefusedAddress: Error {
    public init() {}
}

public enum SafeAddress {
    /// https, exactly this host, port 443, and no user name or password.
    public static func allows(_ url: URL?, host: String) -> Bool {
        guard let url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return false }
        return parts.scheme == "https"
            && parts.percentEncodedHost == host && url.host == host
            && (parts.port == nil || parts.port == 443)
            && parts.user == nil && parts.password == nil
    }
}

/// Refuses every redirect, so a reply can never send the request somewhere else.
public final class NoRedirects: NSObject, URLSessionTaskDelegate {
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

public final class SafeSessionTransport: SafeTransport {
    public let host: String
    public let delegate = NoRedirects()
    public let session: URLSession

    /// No cache, cookies or credential storage.
    public static var configuration: URLSessionConfiguration {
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

    public init(host: String) {
        self.host = host
        session = URLSession(configuration: Self.configuration, delegate: delegate, delegateQueue: nil)
    }

    /// A disallowed address is refused before anything is sent.
    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard SafeAddress.allows(request.url, host: host) else { throw RefusedAddress() }
        let (data, response) = try await session.data(for: request, delegate: delegate)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}
