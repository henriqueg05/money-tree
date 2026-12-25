import Foundation

// What the app and the market helper say to each other. Only prices: there is deliberately no
// field for amounts, units, purchase dates or account names, and no date to ask from.

public enum MarketNames {
    /// The XPC service name.
    public static let service = "pt.henrique.moneytree.market"
    public static let host = "eodhd.com"
}

/// Every reply is a JSON `MarketReply` holding the type named above the method. The helper keeps
/// nothing between requests.
@objc public protocol MarketHelperProtocol {
    /// [MarketMatch]. `text` is a name, code or ISIN.
    func search(key: String, text: String, reply: @escaping (Data) -> Void)
    /// [MarketClose], oldest first, for about the last year. `symbol` is CODE.EXCHANGE.
    func closes(key: String, symbol: String, reply: @escaping (Data) -> Void)
    /// [MarketCheckLine]
    func selfCheck(reply: @escaping (Data) -> Void)
}

/// One of `value` and `failure` is set.
public struct MarketReply<T: Codable>: Codable {
    public var value: T?
    public var failure: MarketFailure?
    public init(value: T? = nil, failure: MarketFailure? = nil) { self.value = value; self.failure = failure }
}
extension MarketReply: Equatable where T: Equatable {}
extension MarketReply: Sendable where T: Sendable {}

/// The JSON `MarketReply` sent over XPC.
public func marketData<T: Codable>(_ reply: MarketReply<T>) -> Data {
    (try? JSONEncoder().encode(reply)) ?? Data()
}

public struct MarketFailure: Error, Codable, Equatable, Sendable {
    public enum Code: String, Codable, Sendable, CaseIterable {
        case wrongKey, limit, notFound, refused, offline, unreadable, badRequest
    }
    public var code: Code
    /// Short plain English for the owner. It depends on the code alone.
    public var message: String

    public init(_ code: Code) {
        self.code = code
        switch code {
        case .wrongKey: message = "EODHD did not accept the key."
        case .limit: message = "The EODHD request limit is reached. Try again later."
        case .notFound: message = "EODHD has no prices under that symbol."
        case .refused: message = "EODHD refused the request."
        case .offline: message = "Could not reach EODHD."
        case .unreadable: message = "The reply from EODHD could not be read."
        case .badRequest: message = "That cannot be sent to EODHD. Check the key and the text."
        }
    }
}

public struct MarketMatch: Codable, Equatable, Sendable {
    public var code: String
    public var exchange: String
    public var name: String
    public var type: String
    public var country: String
    public var currency: String
    public var isin: String?
    public var previousClose: Decimal?
    /// "yyyy-MM-dd"
    public var previousCloseDate: String?
    public init(code: String, exchange: String, name: String, type: String, country: String, currency: String,
                isin: String? = nil, previousClose: Decimal? = nil, previousCloseDate: String? = nil) {
        self.code = code; self.exchange = exchange; self.name = name; self.type = type
        self.country = country; self.currency = currency; self.isin = isin
        self.previousClose = previousClose; self.previousCloseDate = previousCloseDate
    }
}

public struct MarketClose: Codable, Equatable, Sendable {
    /// "yyyy-MM-dd"
    public var day: String
    /// As traded that day, not adjusted.
    public var close: Decimal
    public init(day: String, close: Decimal) { self.day = day; self.close = close }
}

public struct MarketCheckLine: Codable, Equatable, Sendable {
    public var name: String
    public var ok: Bool
    public init(name: String, ok: Bool) { self.name = name; self.ok = ok }
}
