import Foundation
import MarketShared
import SafeWeb

// The helper's own checks: invented replies, a made-up key, a fake transport and no network.

private let key = "invented-key.12345"

private final class FakeMarket: SafeTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [URLRequest] = []
    var status = 200
    var json = "[]"
    var error: Error?

    var requests: [URLRequest] { lock.withLock { seen } }
    func forget() { lock.withLock { seen = [] } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { seen.append(request) }
        if let error { throw error }
        return (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

private struct Checker {
    var lines: [MarketCheckLine] = []
    mutating func check(_ name: String, _ ok: Bool) { lines.append(MarketCheckLine(name: name, ok: ok)) }
}

/// The checks behind `--selftest` and the XPC `selfCheck`.
public func marketSelfCheck() async -> [MarketCheckLine] {
    var c = Checker()
    await checkParsing(&c)
    await checkStatuses(&c)
    await checkRequests(&c)
    await checkInputs(&c)
    checkAddresses(&c)
    await checkRealTransport(&c)
    return c.lines
}

private func exact(_ text: String) -> Decimal { Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))! }

private func checkParsing(_ c: inout Checker) async {
    let market = FakeMarket()
    let service = MarketService(transport: market)
    market.json = """
    [{"Code":"INVT","Exchange":"XETRA","Name":"Invented Fund","Type":"ETF","Country":"Germany","Currency":"EUR",
      "ISIN":"XX0000000001","previousClose":1234.567890123456789,"previousCloseDate":"2026-12-23","isPrimary":true},
     {"Code":"INVC","Exchange":"CC","Name":"Invented Coin","Type":"Currency","Country":"Unknown","Currency":"USD",
      "ISIN":null,"previousClose":null,"previousCloseDate":null}]
    """
    let found = await service.search(key: key, text: "Invented")
    c.check("search results are read, prices without loss", found.failure == nil && found.value == [
        MarketMatch(code: "INVT", exchange: "XETRA", name: "Invented Fund", type: "ETF", country: "Germany",
                    currency: "EUR", isin: "XX0000000001", previousClose: exact("1234.567890123456789"),
                    previousCloseDate: "2026-12-23"),
        MarketMatch(code: "INVC", exchange: "CC", name: "Invented Coin", type: "Currency", country: "Unknown",
                    currency: "USD"),
    ])

    market.json = """
    [{"date":"2026-12-23","open":1,"high":2,"low":0.5,"close":0.1,"adjusted_close":9,"volume":10},
     {"date":"2026-12-22","close":67890.12345678,"adjusted_close":9}]
    """
    let closes = await service.closes(key: key, symbol: "INVC-USD.CC")
    let expected = [MarketClose(day: "2026-12-22", close: exact("67890.12345678")),
                    MarketClose(day: "2026-12-23", close: exact("0.1"))]
    c.check("closes are read as traded, oldest first", closes.failure == nil && closes.value == expected)
    let back = try? JSONDecoder().decode(MarketReply<[MarketClose]>.self, from: marketData(closes))
    c.check("closes cross to the app without loss", back == closes)

    market.json = "[]"
    let none = await service.closes(key: key, symbol: "INVT.US")
    let nothing = await service.search(key: key, text: "nothing")
    c.check("an empty reply is an empty list", none.value == [] && nothing.value == [])

    var unreadable = true
    for json in ["not json " + key, "{\"error\":\"x\"}", "[{\"other\":1}]", ""] {
        market.json = json
        let a = await service.search(key: key, text: "Invented")
        let b = await service.closes(key: key, symbol: "INVT.US")
        unreadable = unreadable && a.value == nil && a.failure == MarketFailure(.unreadable)
            && b.value == nil && b.failure == MarketFailure(.unreadable)
    }
    c.check("a reply that cannot be read is an error", unreadable)
}

private func checkStatuses(_ c: inout Checker) async {
    let market = FakeMarket()
    let service = MarketService(transport: market)
    // A reply that repeats the address, key included.
    market.json = "{\"error\":\"https://eodhd.com/api?api_token=\(key)\"}"
    var failures: [MarketFailure] = []
    let expected: [(Int, MarketFailure.Code)] = [(401, .wrongKey), (402, .limit), (429, .limit), (404, .notFound),
                                                 (301, .refused), (302, .refused), (403, .refused), (500, .offline)]
    var mapped = true
    for (status, code) in expected {
        market.status = status
        market.forget()
        let reply = await service.closes(key: key, symbol: "INVT.US")
        mapped = mapped && reply.value == nil && reply.failure?.code == code && market.requests.count == 1
        if let failure = reply.failure { failures.append(failure) }
    }
    c.check("every status has its failure, after one request", mapped)

    let leaky = URLError(.notConnectedToInternet, userInfo: [NSURLErrorFailingURLStringErrorKey:
                                                             "https://eodhd.com/api?api_token=\(key)"])
    market.error = leaky
    let offline = await service.search(key: key, text: "Invented")
    market.error = RefusedAddress()
    let refused = await service.search(key: key, text: "Invented")
    c.check("a failed send is offline or refused", offline.failure?.code == .offline && refused.failure?.code == .refused)
    failures += [offline.failure, refused.failure].compactMap { $0 }
    failures += MarketFailure.Code.allCases.map { MarketFailure($0) }
    let said = failures.map { String(describing: $0) + String(decoding: marketData(MarketReply<Bool>(failure: $0)), as: UTF8.self) }
    c.check("no failure carries the key or an address", said.allSatisfy { !$0.contains(key) && !$0.contains("api_token") })
}

private func checkRequests(_ c: inout Checker) async {
    let market = FakeMarket()
    // 24 December 2026, 11:00 GMT.
    let service = MarketService(transport: market, now: { Date(timeIntervalSince1970: 1_798_110_000) })
    func asked(_ path: String, _ query: [String]) -> Bool {
        guard market.requests.count == 1, let request = market.requests.first, let url = request.url,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        return request.httpMethod == "GET" && request.httpBody == nil
            && parts.scheme == "https" && parts.host == "eodhd.com" && parts.port == nil && parts.fragment == nil
            && parts.percentEncodedPath == path
            && (parts.queryItems ?? []).map { "\($0.name)=\($0.value ?? "")" } == query
    }
    _ = await service.closes(key: key, symbol: "EURUSD.FOREX")
    c.check("closes ask only for the symbol, the last 366 days",
            asked("/api/eod/EURUSD.FOREX", ["api_token=\(key)", "fmt=json", "from=2025-12-23"]))
    market.forget()
    _ = await service.search(key: key, text: " Invented & Co 100% ")
    c.check("a search asks only for the text, encoded",
            asked("/api/search/Invented%20%26%20Co%20100%25", ["api_token=\(key)", "fmt=json"]))
}

private func checkInputs(_ c: inout Checker) async {
    let market = FakeMarket()
    let service = MarketService(transport: market)
    var refused = true
    for symbol in ["", ".", "..", ".US", "A..B", "A/B", "A?B", "A#B", "A B", "A%2F", "A&from=1", "\u{0410}.US",
                   String(repeating: "A", count: 41)] {
        let reply = await service.closes(key: key, symbol: symbol)
        refused = refused && reply.failure?.code == .badRequest
    }
    c.check("a bad symbol sends nothing", refused && market.requests.isEmpty)
    refused = true
    for text in ["", "   ", ".", "..", "a..b", "a/b", "a?b", "a#b", "a\\b", "a\nb", String(repeating: "a", count: 81)] {
        let reply = await service.search(key: key, text: text)
        refused = refused && reply.failure?.code == .badRequest
    }
    c.check("a bad search text sends nothing", refused && market.requests.isEmpty)
    refused = true
    for bad in ["", "a b", "a&fmt=csv", "a#b", "a/b", "a%26", "a\n", String(repeating: "a", count: 101)] {
        let a = await service.search(key: bad, text: "Invented")
        let b = await service.closes(key: bad, symbol: "INVT.US")
        refused = refused && a.failure?.code == .badRequest && b.failure?.code == .badRequest
    }
    c.check("a bad key sends nothing", refused && market.requests.isEmpty)
}

private let disallowed = [
    "http://eodhd.com/api/eod/A.US", "https://example.com/", "https://eodhd.com.example.com/", "https://xeodhd.com/",
    "https://api.eodhd.com/", "https://eodhd.com./", "https://eodhd%2Ecom/", "https://\u{0435}odhd.com/",
    "https://example.com/eodhd.com", "https://eodhd.com:8443/", "https://eodhd.com:80/", "https://user@eodhd.com/",
    "https://user:word@eodhd.com/", "https://eodhd.com@example.com/",
]

private func checkAddresses(_ c: inout Checker) {
    func allowed(_ s: String) -> Bool { SafeAddress.allows(URL(string: s), host: MarketNames.host) }
    c.check("the price service's address is allowed",
            allowed("https://eodhd.com/api/eod/A.US") && allowed("https://eodhd.com:443/x"))
    c.check("other addresses are refused", disallowed.allSatisfy { !allowed($0) })
}

private func checkRealTransport(_ c: inout Checker) async {
    let real = SafeSessionTransport(host: MarketNames.host)
    // Only refused addresses are given to it, so nothing is sent.
    var refused = true
    for address in disallowed {
        guard let url = URL(string: address) else { continue }
        do { _ = try await real.send(URLRequest(url: url)); refused = false }
        catch { refused = refused && error is RefusedAddress }
    }
    c.check("the real transport refuses them before sending", refused)

    let config = real.session.configuration
    c.check("the session keeps no cache, cookies or passwords",
            config.urlCache == nil && config.httpCookieStorage == nil && !config.httpShouldSetCookies
            && config.urlCredentialStorage == nil)

    // A task that is never started, only to hand to the delegate.
    let here = URL(string: "https://eodhd.com/")!
    let task = real.session.dataTask(with: here)
    let response = HTTPURLResponse(url: here, statusCode: 302, httpVersion: nil, headerFields: nil)!
    var answers: [URLRequest?] = []
    for target in ["https://eodhd.com/other", "https://example.com/"] {
        real.delegate.urlSession(real.session, task: task, willPerformHTTPRedirection: response,
                                 newRequest: URLRequest(url: URL(string: target)!)) { answers.append($0) }
    }
    task.cancel()
    c.check("every redirect is refused",
            answers.count == 2 && answers.allSatisfy { $0 == nil } && real.session.delegate === real.delegate)
}
