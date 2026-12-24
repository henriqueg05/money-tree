import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// Where the vault key is guarded.
public enum KeyChip: Equatable {
    /// In the Keychain only, for a Mac without a Secure Enclave.
    case keychain
    /// Wrapped by a Secure Enclave key in `money.key`. Tests leave `userPresence` off.
    case enclave(userPresence: Bool)
}

/// The points where a test can make moving or changing the key fail.
public enum KeyStep: CaseIterable {
    case beforeWrite, afterWrite, readBack, beforeDelete, chipOpen
    /// Changing the key, in this order. `oldItemGone` is only for the chip, `keyPlaced` only for the Keychain.
    case changeStart, keyStaged, fileStaged, swapped, backupRenewed, oldItemGone, keyPlaced
}

/// `money.key`: the vault key, sealed to a key that never leaves this Mac's Secure Enclave.
/// Nothing in it is of any use on another Mac.
struct KeyFile: Codable {
    var version = 1
    /// The enclave's own wrapped form of its private key.
    var enclaveKey: Data
    var encapsulated: Data
    var wrapped: Data

    private static let suite = HPKE.Ciphersuite.P256_SHA256_AES_GCM_256
    private static let info = Data("pt.henrique.moneytree.vault-key.v1".utf8)

    static func wrap(_ key: SymmetricKey, userPresence: Bool, context: LAContext?) throws -> KeyFile {
        var error: Unmanaged<CFError>?
        let flags: SecAccessControlCreateFlags = userPresence ? [.privateKeyUsage, .userPresence] : [.privateKeyUsage]
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, flags, &error)
        else { throw VaultError.keyFile }
        let enclave = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access, authenticationContext: context)
        var sender = try HPKE.Sender(recipientKey: enclave.publicKey, ciphersuite: suite, info: info)
        let sealed = try sender.seal(key.withUnsafeBytes { Data($0) })
        return KeyFile(enclaveKey: enclave.dataRepresentation, encapsulated: sender.encapsulatedKey, wrapped: sealed)
    }

    /// The only step that needs the owner. Throws `cancelled` when he does not give it.
    func unwrap(context: LAContext?) throws -> SymmetricKey {
        guard version == 1 else { throw VaultError.keyFile }
        do {
            let enclave = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: enclaveKey, authenticationContext: context)
            var recipient = try HPKE.Recipient(privateKey: enclave, ciphersuite: Self.suite, info: Self.info, encapsulatedKey: encapsulated)
            let bytes = try recipient.open(wrapped)
            guard bytes.count == 32 else { throw VaultError.keyFile }
            return SymmetricKey(data: bytes)
        } catch {
            if Self.isRefusal(error) { throw VaultError.cancelled }
            throw error
        }
    }

    /// The owner said no, or could not be asked. Anything else means the file is of no use here.
    static func isRefusal(_ error: Error) -> Bool {
        var next: NSError? = error as NSError
        while let e = next {
            switch (e.domain, e.code) {
            case (LAError.errorDomain, -1), (LAError.errorDomain, -2), (LAError.errorDomain, -3), (LAError.errorDomain, -4),
                 (LAError.errorDomain, -9), (LAError.errorDomain, -10), (LAError.errorDomain, -1004),
                 ("CryptoTokenKit", -4), ("CryptoTokenKit", -5), ("CryptoTokenKit", -9),
                 (NSOSStatusErrorDomain, -128), (NSOSStatusErrorDomain, -25293), (NSOSStatusErrorDomain, -25308):
                return true
            default:
                next = e.userInfo[NSUnderlyingErrorKey] as? NSError
            }
        }
        return false
    }

    static func read(_ url: URL) throws -> KeyFile {
        try JSONDecoder().decode(KeyFile.self, from: Data(contentsOf: url))
    }

    func write(to url: URL) throws { try SafeFile.write(JSONEncoder().encode(self), to: url) }
}

/// Files that are either the old one or the new one, never half of each, also after a power cut.
enum SafeFile {
    static func temporary(_ url: URL) -> URL { url.appendingPathExtension("new") }

    /// Written whole beside its target, private, read back, flushed to the disk, then renamed over it.
    static func write(_ data: Data, to url: URL) throws {
        let fm = FileManager.default, temp = temporary(url)
        try? fm.removeItem(at: temp)
        do {
            guard fm.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]),
                  (try? Data(contentsOf: temp)) == data else { throw VaultError.notWritten }
            let handle = try FileHandle(forWritingTo: temp)
            defer { try? handle.close() }
            if fcntl(handle.fileDescriptor, F_FULLFSYNC) != 0 { try handle.synchronize() }
            try move(temp, over: url)
        } catch {
            try? fm.removeItem(at: temp)
            throw error
        }
    }

    /// Throws only when nothing was renamed.
    static func move(_ from: URL, over to: URL) throws {
        guard rename(from.path, to.path) == 0 else { throw VaultError.notWritten }
        let folder = open(to.deletingLastPathComponent().path, O_RDONLY)
        guard folder >= 0 else { return }
        if fcntl(folder, F_FULLFSYNC) != 0 { fsync(folder) }
        close(folder)
    }
}
