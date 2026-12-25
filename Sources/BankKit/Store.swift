import BankShared
import Foundation
import Security

/// The Keychain item the helper used to keep. It is only read, to move it into the vault, and deleted.
protocol OldItem: Sendable {
    /// nil only when nothing is stored. Any other trouble throws.
    func read() throws -> Data?
    func delete() throws
}

struct KeychainItem: OldItem {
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

    func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw failure(status) }
    }
}
