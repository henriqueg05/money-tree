import Foundation

// What the app and the bank helper say to each other. Money is whole cents in Int.

public enum BankNames {
    /// The XPC service name, and the helper's Keychain service.
    public static let service = "pt.henrique.moneytree.bank"
    public static let redirect = "https://localhost/moneytree"
}

/// Every reply is a JSON `BankReply` holding the type named above the method.
@objc public protocol BankHelperProtocol {
    /// BankStatus
    func status(reply: @escaping (Data) -> Void)
    /// BankStatus
    func setUp(applicationID: String, pem: Data, reply: @escaping (Data) -> Void)
    /// BankAuthorization
    func beginAuthorization(reply: @escaping (Data) -> Void)
    /// BankStatus
    func finishAuthorization(pastedAddress: String, reply: @escaping (Data) -> Void)
    /// BankFetch
    func fetch(longest: Bool, reply: @escaping (Data) -> Void)
    /// BankDisconnection
    func disconnect(reply: @escaping (Data) -> Void)
    /// [BankCheckLine]
    func selfCheck(reply: @escaping (Data) -> Void)
}

/// One of the two is set.
public struct BankReply<T: Codable>: Codable {
    public var value: T?
    public var failure: BankFailure?
    public init(value: T? = nil, failure: BankFailure? = nil) { self.value = value; self.failure = failure }
}
extension BankReply: Equatable where T: Equatable {}
extension BankReply: Sendable where T: Sendable {}

public struct BankFailure: Error, Codable, Equatable, Sendable {
    public enum Code: String, Codable, Sendable {
        case notSetUp, notConnected, badKey, wrongState, noCode, bankRefused, rateLimited, dailyLimit, network, keychain, badResponse
    }
    public var code: Code
    /// Short plain English for the owner.
    public var message: String
    public var until: Date?
    public init(code: Code, message: String, until: Date? = nil) { self.code = code; self.message = message; self.until = until }
}

public struct BankAccountInfo: Codable, Equatable, Sendable {
    /// The bank's identification_hash.
    public var key: String
    public var name: String
    /// The last 3 characters only. The IBAN itself never crosses to the app.
    public var ibanTail: String
    public var updatesToday: Int
    public init(key: String, name: String, ibanTail: String, updatesToday: Int) {
        self.key = key; self.name = name; self.ibanTail = ibanTail; self.updatesToday = updatesToday
    }
}

public struct BankStatus: Codable, Equatable, Sendable {
    public var hasKey: Bool
    public var connected: Bool
    public var validUntil: Date?
    public var accounts: [BankAccountInfo]
    public var waitUntil: Date?
    public init(hasKey: Bool, connected: Bool, validUntil: Date? = nil, accounts: [BankAccountInfo] = [], waitUntil: Date? = nil) {
        self.hasKey = hasKey; self.connected = connected; self.validUntil = validUntil
        self.accounts = accounts; self.waitUntil = waitUntil
    }
}

public struct BankAuthorization: Codable, Equatable, Sendable {
    public var url: URL
    public init(url: URL) { self.url = url }
}

public struct BankRow: Codable, Equatable, Sendable {
    public var ref: String?
    /// "yyyy-MM-dd"
    public var date: String
    public var text: String
    /// Signed: negative is money out.
    public var cents: Int
    public var pending: Bool
    public var mcc: String?
    public var balanceAfterCents: Int?
    public init(ref: String? = nil, date: String, text: String, cents: Int, pending: Bool, mcc: String? = nil, balanceAfterCents: Int? = nil) {
        self.ref = ref; self.date = date; self.text = text; self.cents = cents
        self.pending = pending; self.mcc = mcc; self.balanceAfterCents = balanceAfterCents
    }
}

public struct BankAccountData: Codable, Equatable, Sendable {
    public var account: BankAccountInfo
    public var bookedCents: Int?
    public var availableCents: Int?
    public var rows: [BankRow]
    public var skipped: Int
    public var failure: BankFailure?
    public init(account: BankAccountInfo, bookedCents: Int? = nil, availableCents: Int? = nil, rows: [BankRow] = [],
                skipped: Int = 0, failure: BankFailure? = nil) {
        self.account = account; self.bookedCents = bookedCents; self.availableCents = availableCents
        self.rows = rows; self.skipped = skipped; self.failure = failure
    }
}

public struct BankFetch: Codable, Equatable, Sendable {
    public var accounts: [BankAccountData]
    public var status: BankStatus
    public init(accounts: [BankAccountData], status: BankStatus) { self.accounts = accounts; self.status = status }
}

public struct BankDisconnection: Codable, Equatable, Sendable {
    public var endedAtBank: Bool
    public init(endedAtBank: Bool) { self.endedAtBank = endedAtBank }
}

public struct BankCheckLine: Codable, Equatable, Sendable {
    public var name: String
    public var ok: Bool
    public init(name: String, ok: Bool) { self.name = name; self.ok = ok }
}
