import BankShared
import Foundation
import Security

/// Where the one record is kept: the Keychain.
protocol BankStore: Sendable {
    /// nil only when nothing is stored. Any other trouble throws.
    func read() throws -> Data?
    func write(_ data: Data) throws
    func delete() throws
}

struct KeychainStore: BankStore {
    let service: String

    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
         kSecAttrAccount: "bank-link", kSecAttrSynchronizable: false]
    }

    private func failure(_ status: OSStatus) -> BankFailure {
        BankFailure(code: .keychain, message: "The Keychain did not allow this (error \(status)).")
    }

    func read() throws -> Data? {
        var q = query
        q[kSecReturnData] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw failure(status) }
        return data
    }

    /// Updates in place and adds only when missing, so a failure never loses what was there.
    func write(_ data: Data) throws {
        let change = [kSecValueData: data] as CFDictionary
        var status = SecItemUpdate(query as CFDictionary, change)
        if status == errSecItemNotFound {
            var q = query
            q[kSecValueData] = data
            status = SecItemAdd(q as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw failure(status) }
    }

    func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw failure(status) }
    }
}

struct StoredAccount: Codable {
    var uid: String
    var hash: String
    var name: String
    var ibanTail: String
    /// When each update of the last 24 hours started.
    var updates: [Date] = []

    func recent(_ now: Date) -> [Date] { updates.filter { $0 > now.addingTimeInterval(-86_400) }.sorted() }

    func info(_ now: Date) -> BankAccountInfo {
        BankAccountInfo(key: hash, name: name, ibanTail: ibanTail, updatesToday: recent(now).count)
    }
}

struct BankRecord: Codable {
    var appID: String
    /// PKCS#1.
    var key: Data
    var sessionID: String?
    var accounts: [StoredAccount] = []
    var validUntil: Date?
    var waitUntil: Date?
    var pendingState: String?
    var pendingValidUntil: Date?
}
