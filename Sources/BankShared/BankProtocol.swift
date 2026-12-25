import Foundation

// What the app and the bank helper say to each other. Money is whole cents in Int.

public enum BankNames {
    /// The XPC service name, and the Keychain service of the item the helper used to keep.
    public static let service = "pt.henrique.moneytree.bank"
    public static let redirect = "https://localhost/moneytree"
}

/// Printing, interpolating or dumping one of these shows only "hidden".
public protocol HiddenWhenPrinted: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {}

public extension HiddenWhenPrinted {
    var description: String { "hidden" }
    var debugDescription: String { "hidden" }
    var customMirror: Mirror { Mirror(self, children: [Mirror.Child]()) }
}

public struct StoredAccount: Codable, Equatable, Sendable, HiddenWhenPrinted {
    public var uid: String
    public var hash: String
    public var name: String
    public var ibanTail: String
    /// When each update of the last 24 hours started.
    public var updates: [Date] = []
    public init(uid: String, hash: String, name: String, ibanTail: String, updates: [Date] = []) {
        self.uid = uid; self.hash = hash; self.name = name; self.ibanTail = ibanTail; self.updates = updates
    }

    public func recent(_ now: Date) -> [Date] { updates.filter { $0 > now.addingTimeInterval(-86_400) }.sorted() }

    public func info(_ now: Date) -> BankAccountInfo {
        BankAccountInfo(key: hash, name: name, ibanTail: ibanTail, updatesToday: recent(now).count)
    }
}

/// Everything secret about the bank link. The app keeps it in the vault and sends it with each request.
public struct BankRecord: Codable, Equatable, Sendable, HiddenWhenPrinted {
    public static let dailyUpdates = 4

    public var appID: String
    /// PKCS#1.
    public var key: Data
    public var sessionID: String?
    public var accounts: [StoredAccount] = []
    public var validUntil: Date?
    public var waitUntil: Date?
    public var pendingState: String?
    public var pendingValidUntil: Date?
    public init(appID: String, key: Data) { self.appID = appID; self.key = key }

    /// Counts an update about to be asked for, so that it counts even when no reply comes back.
    public mutating func countAttempt(_ time: Date) {
        if let waitUntil, waitUntil > time { return }
        for i in accounts.indices {
            let recent = accounts[i].recent(time)
            if recent.count < Self.dailyUpdates { accounts[i].updates = recent + [time] }
        }
    }
}

/// The vault's section for the bank link.
public struct BankSecrets: Codable, Equatable, Sendable, HiddenWhenPrinted {
    public static let section = "bankSecrets"

    public var record: BankRecord?
    /// The helper's old Keychain item is deleted, or there never was one.
    public var oldGone: Bool
    public init(record: BankRecord?, oldGone: Bool) { self.record = record; self.oldGone = oldGone }
}

/// Every reply is a JSON `BankReply` holding the type named above the method. `record` is a JSON
/// `BankRecord`. The helper keeps nothing between requests.
@objc public protocol BankHelperProtocol {
    /// BankStatus
    func status(record: Data?, reply: @escaping (Data) -> Void)
    /// BankStatus
    func setUp(applicationID: String, pem: Data, record: Data?, reply: @escaping (Data) -> Void)
    /// BankAuthorization
    func beginAuthorization(record: Data?, reply: @escaping (Data) -> Void)
    /// BankStatus
    func finishAuthorization(pastedAddress: String, record: Data?, reply: @escaping (Data) -> Void)
    /// BankFetch. `attempt` is the time the app already counted in the record.
    func fetch(longest: Bool, attempt: Date, record: Data?, reply: @escaping (Data) -> Void)
    /// BankDisconnection. Ends the record's session at the bank.
    func disconnect(record: Data?, reply: @escaping (Data) -> Void)
    /// Bool: whether there is an old Keychain item. Its record comes back in the reply.
    func oldItem(reply: @escaping (Data) -> Void)
    /// Bool: the old Keychain item is gone.
    func removeOldItem(reply: @escaping (Data) -> Void)
    /// [BankCheckLine]
    func selfCheck(reply: @escaping (Data) -> Void)
}

/// One of `value` and `failure` is set.
public struct BankReply<T: Codable>: Codable {
    public var value: T?
    public var failure: BankFailure?
    /// The record as it is now, only when the request changed it. Also set with a failure.
    public var record: BankRecord?
    /// A session that was replaced. It is ended only once `record` is saved.
    public var retired: BankRecord?
    public init(value: T? = nil, failure: BankFailure? = nil, record: BankRecord? = nil, retired: BankRecord? = nil) {
        self.value = value; self.failure = failure; self.record = record; self.retired = retired
    }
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
    /// Rows left out because they are in another currency. Not part of `skipped`.
    public var foreign: Int?
    /// True when a balance was left out for the same reason.
    public var foreignBalance: Bool?
    public init(account: BankAccountInfo, bookedCents: Int? = nil, availableCents: Int? = nil, rows: [BankRow] = [],
                skipped: Int = 0, failure: BankFailure? = nil, foreign: Int? = nil, foreignBalance: Bool? = nil) {
        self.account = account; self.bookedCents = bookedCents; self.availableCents = availableCents
        self.rows = rows; self.skipped = skipped; self.failure = failure
        self.foreign = foreign; self.foreignBalance = foreignBalance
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
