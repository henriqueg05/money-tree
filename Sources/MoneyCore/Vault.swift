import CryptoKit
import Foundation
import LocalAuthentication
import Security

public enum VaultError: LocalizedError {
    case missingKey, badRecoveryKey, cannotOpen, cancelled, keyFile, notWritten, keychain(OSStatus)
    case notACopy, badCopy, notEmpty
    public var errorDescription: String? {
        switch self {
        case .notACopy: "That file is not an encrypted copy from this app."
        case .badCopy: "That recovery key does not open this copy, or the copy is damaged."
        case .notEmpty: "There is already data here. Open it first, then restore from Security."
        case .missingKey: "The data file is here but this Mac cannot open its key. Enter your recovery key."
        case .badRecoveryKey: "That recovery key does not open this file."
        case .cannotOpen: "The data file is damaged or was changed outside the app."
        case .cancelled: "Not unlocked."
        case .keyFile: "The key file could not be written and checked."
        case .notWritten: "The file could not be written to the disk."
        case .keychain(let s): "Keychain error \(s): \(SecCopyErrorMessageString(s, nil) as String? ?? "unknown")"
        }
    }
}

/// One file, sealed with AES-256-GCM. The key is never in that file: it is in the Keychain, or in
/// `money.key` beside it, wrapped by the Secure Enclave.
/// GCM also authenticates, so an edited file is refused instead of half-read.
public struct Vault {
    public let url: URL
    public let service: String
    public let chip: KeyChip
    /// Where the highest save counter opened or written here is remembered, outside the vault.
    private let seen: UserDefaults?
    /// For tests: throws to make one step of moving or changing the key fail.
    private let hook: ((KeyStep) throws -> Void)?

    /// "MTV1" files have no counter. "MTV2" is followed by eight bytes of it, and all twelve are authenticated.
    private static let header1 = Data("MTV1".utf8), header2 = Data("MTV2".utf8)

    public init(url: URL, service: String, chip: KeyChip = .keychain, seen: UserDefaults? = nil,
                hook: ((KeyStep) throws -> Void)? = nil) {
        self.url = url; self.service = service; self.chip = chip; self.seen = seen; self.hook = hook
    }

    public var exists: Bool { present(url) }
    /// The previous version, written on every save.
    public var backupURL: URL { url.appendingPathExtension("bak") }
    private var hasBackup: Bool { present(backupURL) }
    /// The wrapped key, beside the vault.
    public var keyFileURL: URL { url.deletingLastPathComponent().appendingPathComponent("money.key") }
    private var hasKeyFile: Bool { present(keyFileURL) }
    private func present(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }

    /// Loads the data, or creates a new vault on first run. It never makes a new key
    /// while an old file, backup or key file exists, because that would lock the old data out for good.
    /// A missing file with a backup beside it is a damaged vault, not a first run.
    public func open(context: LAContext? = nil) throws -> (VaultData, SymmetricKey) {
        if let key = try findKey([url, backupURL], context) {
            if exists { return (try load(key), key) }
            guard !hasBackup else { throw VaultError.cannotOpen }
            return (VaultData.starter(), key)
        }
        guard !exists, !hasBackup, !hasKeyFile, !keyChangePending else { throw VaultError.missingKey }
        let key = SymmetricKey(size: .bits256)
        try storeKey(key, Self.account)
        return (VaultData.starter(), key)
    }

    /// A key that opens only the backup is still the right key: it is kept,
    /// and `cannotOpen` tells the caller to offer the backup.
    /// A wrong key changes nothing.
    public func recover(with text: String, context: LAContext? = nil) throws -> (VaultData, SymmetricKey) {
        guard let key = Self.key(from: text) else { throw VaultError.badRecoveryKey }
        let data = try? load(key)
        guard data != nil || opens(backupURL, key) else { throw VaultError.badRecoveryKey }
        try keep(key, context)
        guard let data else { throw VaultError.cannotOpen }
        return (data, key)
    }

    public func load(_ key: SymmetricKey) throws -> VaultData { try read(url, key).data }

    /// When the backup was saved, or nil if there is none that really opens with this key.
    public func backupDate(_ key: SymmetricKey) -> Date? {
        guard opens(backupURL, key) else { return nil }
        return try? FileManager.default.attributesOfItem(atPath: backupURL.path)[.modificationDate] as? Date
    }

    /// The same, finding the key first.
    public func backupDate(context: LAContext? = nil) throws -> Date? {
        try findKey([backupURL], context).flatMap(backupDate)
    }

    /// Puts the backup in place of the main file. The backup is checked before anything is
    /// touched, the old main file is renamed and kept, and the backup stays where it is.
    public func restoreBackup(context: LAContext? = nil) throws -> (VaultData, SymmetricKey) {
        guard let key = try findKey([backupURL], context) else { throw VaultError.missingKey }
        let data = try read(backupURL, key).data
        let fm = FileManager.default
        if exists { try setAside(url) }
        try fm.copyItem(at: backupURL, to: url)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return (data, key)
    }

    public func save(_ data: VaultData, _ key: SymmetricKey) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let present = exists
        // Only a counter that authenticates is believed.
        var onDisk: UInt64?
        if present { onDisk = try? read(url, key).counter }
        let counter = nextCounter(after: onDisk)
        let sealed = try Self.seal(JSONEncoder().encode(data), key, counter)
        if present { // keep the previous version in case a write goes wrong
            if onDisk == nil {
                try setAside(url) // a damaged file never becomes the backup and is never written over
            } else {
                if hasBackup, !opens(backupURL, key) { try setAside(backupURL) }
                try? fm.removeItem(at: backupURL)
                try? fm.copyItem(at: url, to: backupURL)
            }
        }
        try SafeFile.write(sealed, to: url)
        remember(counter)
    }

    // MARK: Encrypted copies

    /// The data as one file in the vault's own format, under the vault key.
    public func copyData(_ data: VaultData, _ key: SymmetricKey) throws -> Data {
        try Self.seal(JSONEncoder().encode(data), key, (try? read(url, key).counter) ?? 0)
    }

    /// What is in a copy. Reads nothing here and changes nothing.
    public static func openCopy(_ raw: Data, recoveryKey: String) throws -> (VaultData, SymmetricKey) {
        guard raw.starts(with: header1) || raw.starts(with: header2) else { throw VaultError.notACopy }
        guard let key = key(from: recoveryKey), let opened = try? unseal(raw, key) else { throw VaultError.badCopy }
        return (opened.data, key)
    }

    /// Replaces the data with a copy's, under the current key. The file as it was is kept beside it.
    public func replace(with data: VaultData, _ key: SymmetricKey, context: LAContext? = nil) throws {
        try settleKeyChange(key, context: context)
        if exists { try FileManager.default.copyItem(atPath: url.path, toPath: freeName(url, "before-restore")) }
        try save(data, key)
    }

    /// No vault, backup, key file or unfinished change of key.
    public var isEmptyHere: Bool { !exists && !hasBackup && !hasKeyFile && !keyChangePending }

    /// Restores where there is no data. A key already in the Keychain stays the key; otherwise the
    /// copy's key becomes it. Returns the one now in use. On failure nothing is left behind.
    public func restoreOnEmpty(_ data: VaultData, copyKey: SymmetricKey, context: LAContext? = nil) throws -> SymmetricKey {
        guard isEmptyHere else { throw VaultError.notEmpty }
        let stored = try readKey(Self.account)
        let key = stored ?? copyKey
        do {
            try save(data, key)
            if stored == nil { try keep(key, context) }
        } catch {
            // Both were absent a moment ago, so they are from this attempt.
            try? remove(url)
            try? remove(keyFileURL)
            throw error
        }
        return key
    }

    /// Restores where there are files and none of the keys here opens the vault. They are copied under
    /// other names first. A key that can still be read here stays the key; otherwise the copy's becomes it.
    /// Returns the one now in use. On failure the files are as they were.
    public func restoreOverUnopened(_ data: VaultData, copyKey: SymmetricKey, context: LAContext? = nil) throws -> SymmetricKey {
        do {
            if let key = try findKey([url], context), opens(url, key) { throw VaultError.notEmpty }
        } catch VaultError.missingKey {} // an unfinished change of key whose new key cannot be read
        var known = try chipKey(keyFileURL, context)
        if known == nil { known = try readKey(Self.account) }
        let key = known ?? copyKey
        let fm = FileManager.default, hadMain = exists
        var mainCopy: URL?, backupCopy: URL?
        do {
            if hadMain {
                let copy = URL(fileURLWithPath: freeName(url, "damaged"))
                try fm.copyItem(at: url, to: copy)
                mainCopy = copy
            }
            if hasBackup {
                let copy = URL(fileURLWithPath: freeName(backupURL, "damaged"))
                try fm.copyItem(at: backupURL, to: copy)
                backupCopy = copy
            }
            let counter = nextCounter(after: nil)
            try SafeFile.write(Self.seal(JSONEncoder().encode(data), key, counter), to: url)
            if known == nil { try keep(key, context) }
            remember(counter)
        } catch {
            if let mainCopy { try? SafeFile.move(mainCopy, over: url) } else if !hadMain { try? remove(url) }
            if let backupCopy { try? remove(backupCopy) }
            throw error
        }
        if backupCopy != nil { try? remove(backupURL) } // kept under its other name
        return key
    }

    // MARK: Older copies

    /// Call after opening or restoring. True when the file is older than one opened or saved here before.
    public func noteOpened(_ key: SymmetricKey) -> Bool {
        guard let counter = try? read(url, key).counter else { return false }
        if let last = lastSeen, counter < last { return true }
        remember(counter)
        return false
    }

    private var seenName: String { "vault-counter:" + url.standardizedFileURL.path }
    private var lastSeen: UInt64? { seen?.string(forKey: seenName).flatMap(UInt64.init) }
    private func remember(_ counter: UInt64) { seen?.set(String(counter), forKey: seenName) }
    private func nextCounter(after onDisk: UInt64?) -> UInt64 {
        let last = max(onDisk ?? 0, lastSeen ?? 0)
        return last == .max ? last : last + 1
    }

    // MARK: Moving the key into the chip

    /// Writes `money.key` and proves it, from disk, to hold this key and to open the vault.
    /// The Keychain is left alone, so on any failure the old way still works.
    public func moveKeyToChip(_ key: SymmetricKey, context: LAContext? = nil) throws {
        guard case .enclave(let userPresence) = chip else { throw VaultError.keyFile }
        _ = try load(key)
        do { return try checkKeyFile(key, context) } // already there and good
        catch VaultError.cancelled { throw VaultError.cancelled }
        catch {}
        try writeKeyFile(key, userPresence, context)
    }

    /// Removes the Keychain item once the owner has shown that he has the recovery key.
    /// False when what he typed is not its end; nothing is changed then.
    public func retireKeychainKey(typed: String, key: SymmetricKey, context: LAContext? = nil) throws -> Bool {
        guard Self.isEnd(typed, of: key) else { return false }
        guard chip != .keychain else { throw VaultError.keyFile }
        _ = try load(key)
        try checkKeyFile(key, context)
        try hook?(.beforeDelete)
        try removeKey(Self.account)
        return true
    }

    /// Whether the Keychain still has an item. Asks for no secret, so it asks the owner for nothing.
    public func hasKeychainKey() -> Bool { hasItem(Self.account) }

    private func writeKeyFile(_ key: SymmetricKey, _ userPresence: Bool, _ context: LAContext?) throws {
        try hook?(.beforeWrite)
        try KeyFile.wrap(key, userPresence: userPresence, context: context).write(to: keyFileURL)
        try hook?(.afterWrite)
        try checkKeyFile(key, context)
    }

    private func checkKeyFile(_ key: SymmetricKey, _ context: LAContext?) throws {
        try hook?(.readBack)
        let back = try keyFromFile(keyFileURL, context)
        guard back == key, opens(url, back) || opens(backupURL, back) else { throw VaultError.keyFile }
    }

    private func keyFromFile(_ file: URL, _ context: LAContext?) throws -> SymmetricKey {
        let wrapped = try KeyFile.read(file)
        try hook?(.chipOpen)
        return try wrapped.unwrap(context: context)
    }

    /// The same, or nil when there is no such file or it is of no use here. Throws only when the owner refused.
    private func chipKey(_ file: URL, _ context: LAContext?) throws -> SymmetricKey? {
        guard chip != .keychain, present(file) else { return nil }
        do { return try keyFromFile(file, context) }
        catch VaultError.cancelled { throw VaultError.cancelled }
        catch { return nil }
    }

    /// After a recovery: into the chip if that can be done and proved, otherwise into the Keychain.
    private func keep(_ key: SymmetricKey, _ context: LAContext?) throws {
        if case .enclave(let userPresence) = chip {
            do {
                try writeKeyFile(key, userPresence, context)
                try hook?(.beforeDelete)
                deleteKey()
                return
            } catch {} // the Keychain still works
        }
        try storeKey(key, Self.account)
    }

    /// The key from `money.key`, or else from the Keychain. The first file is the one wanted:
    /// a key that opens it wins. The Keychain's secret is not read when `money.key` already does.
    /// After an interrupted change of key the new key is still in its waiting place, so that is tried too.
    private func findKey(_ files: [URL], _ context: LAContext?) throws -> SymmetricKey? {
        var found: [SymmetricKey] = []
        /// Set when a waiting key is there but cannot be read: it may be the right one for the main file.
        var waiting: Error?
        for file in [keyFileURL, nextKeyURL] {
            if let key = try chipKey(file, context) {
                if opens(files[0], key) { return key }
                found.append(key)
            } else if file == nextKeyURL, present(file) {
                waiting = VaultError.missingKey
            }
        }
        var stored: SymmetricKey?, refused: Error?
        do { stored = try readKey(Self.account) } catch { refused = error }
        do { if let key = try readKey(Self.nextAccount) { found.append(key) } } catch { waiting = error }
        if let stored { found.append(stored) }
        for file in files {
            if let key = found.first(where: { opens(file, $0) }) { return key }
            // Then the main file is not called damaged, and the backup is not offered in its place.
            if file == url, exists, let waiting { throw waiting }
        }
        if let refused { throw refused }
        let here = files.filter(present)
        guard !here.isEmpty else { return stored }
        // A whole file that no key opens may be a copy from before the key was changed: ask for its recovery key.
        // Files that are not vaults any more are damaged, whatever the key.
        return here.contains(where: looksWhole) ? nil : stored ?? found.first
    }

    // MARK: Changing the key

    // The new key and the new file wait beside the old ones under these names. Renaming the new file over
    // the vault is the one moment of change: until then the old key counts, and from then on the new one.
    // The waiting key is the last thing to go, so whatever is left undone is seen at the next unlock.
    private var nextURL: URL { url.appendingPathExtension("next") }
    private var nextBackupURL: URL { backupURL.appendingPathExtension("next") }
    private var nextKeyURL: URL { keyFileURL.appendingPathExtension("next") }

    /// Whether a change of key was interrupted. Asks for no secret.
    public var keyChangePending: Bool {
        [nextURL, nextBackupURL, nextKeyURL].contains { present($0) || present(SafeFile.temporary($0)) }
            || hasItem(Self.nextAccount)
    }

    /// Puts the vault under `new`, once the owner has shown that he has it. If this throws, the vault is
    /// unchanged and `old` counts. If it returns, `new` counts; false means that something under the old
    /// key is still there, which `settleKeyChange` removes at the next unlock.
    public func changeKey(from old: SymmetricKey, to new: SymmetricKey, context: LAContext? = nil) throws -> Bool {
        try settleKeyChange(old, context: context)
        guard old != new else { throw VaultError.keyFile }
        guard let raw = try? Data(contentsOf: url) else { throw VaultError.cannotOpen }
        let current = try Self.unseal(raw, old)
        let counter = nextCounter(after: current.counter)
        do {
            try hook?(.changeStart)
            if case .enclave(let userPresence) = chip {
                try KeyFile.wrap(new, userPresence: userPresence, context: context).write(to: nextKeyURL)
                guard try chipKey(nextKeyURL, context) == new else { throw VaultError.keyFile }
            } else {
                try storeKey(new, Self.nextAccount)
                guard try readKey(Self.nextAccount) == new else { throw VaultError.keyFile }
            }
            try hook?(.keyStaged)
            // The same contents under the new key, checked from the disk.
            try SafeFile.write(Self.seal(current.plain, new, counter), to: nextURL)
            let back = try read(nextURL, new)
            guard back.plain == current.plain, back.counter == counter else { throw VaultError.notWritten }
            try hook?(.fileStaged)
            guard (try? Data(contentsOf: url)) == raw else { throw VaultError.cannotOpen } // changed meanwhile
            try SafeFile.move(nextURL, over: url)
        } catch {
            try? clearWaiting() // what stays is removed at the next unlock
            throw error
        }
        remember(counter)
        do {
            try hook?(.swapped)
            try settleKeyChange(new, context: context)
            return true
        } catch { return false }
    }

    /// Finishes or undoes an interrupted change of key. `key` is the one that opens the vault, and that
    /// decides which. Call it after opening and before saving. Every step can be repeated, and no key is
    /// removed before the one that opens the vault is proved to be kept. True when there was something to do.
    @discardableResult
    public func settleKeyChange(_ key: SymmetricKey, context: LAContext? = nil) throws -> Bool {
        guard keyChangePending else { return false }
        guard let raw = try? Data(contentsOf: url) else { throw VaultError.cannotOpen }
        _ = try Self.unseal(raw, key)
        if try chipKey(nextKeyURL, context) == key {
            try renewBackup(raw, key, context)
            try hook?(.backupRenewed)
            try removeKey(Self.account)
            try removeKey(Self.nextAccount)
            try hook?(.oldItemGone)
            try clearFiles()
            try SafeFile.move(nextKeyURL, over: keyFileURL) // the old key ends here
        } else if try readKey(Self.nextAccount) == key {
            try renewBackup(raw, key, context)
            try hook?(.backupRenewed)
            try storeKey(key, Self.account)
            guard try readKey(Self.account) == key else { throw VaultError.keyFile }
            try hook?(.keyPlaced)
            try remove(keyFileURL)
            try clearWaiting()
        } else {
            var kept = try chipKey(keyFileURL, context) == key
            if !kept { kept = try readKey(Self.account) == key }
            guard kept else { throw VaultError.keyFile }
            try renewBackup(raw, key, context) // after a recovery it can still be under the other key
            try clearWaiting()
        }
        return true
    }

    /// Puts a copy of the vault in place of a backup that is under the old key, or missing.
    /// A backup that no key here opens is renamed and kept.
    private func renewBackup(_ raw: Data, _ key: SymmetricKey, _ context: LAContext?) throws {
        guard !opens(backupURL, key) else { return }
        try SafeFile.write(raw, to: nextBackupURL)
        _ = try read(nextBackupURL, key)
        if hasBackup {
            var known = false
            if let old = try chipKey(keyFileURL, context) { known = opens(backupURL, old) }
            if !known, let old = try? readKey(Self.account) { known = opens(backupURL, old) }
            if !known { try setAside(backupURL) }
        }
        try SafeFile.move(nextBackupURL, over: backupURL)
    }

    /// The waiting key goes last.
    private func clearWaiting() throws {
        try clearFiles()
        try removeKey(Self.nextAccount)
        try remove(nextKeyURL)
    }

    /// Waiting files, and any half-written one, which can be under the old key.
    private func clearFiles() throws {
        for file in [nextURL, nextBackupURL] { try remove(file) }
        for file in [url, nextURL, nextBackupURL, keyFileURL, nextKeyURL] { try remove(SafeFile.temporary(file)) }
    }

    private func remove(_ file: URL) throws {
        if present(file) { try FileManager.default.removeItem(at: file) }
    }

    // MARK: Damaged copies

    /// Files that were set aside: ones that would not open, and the data from before a restore.
    public func damagedCopies() -> [DamagedCopy] {
        let fm = FileManager.default, folder = url.deletingLastPathComponent()
        let starts = [url, backupURL].map { $0.lastPathComponent + ".damaged-" } + [url.lastPathComponent + ".before-restore-"]
        let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { name in starts.contains { name.hasPrefix($0) } }.sorted().map { name in
            let file = folder.appendingPathComponent(name)
            return DamagedCopy(url: file, date: (try? fm.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date)
        }
    }

    /// Only ever after the owner said yes to these very copies. Anything else is left alone.
    public func deleteDamagedCopies(_ copies: [DamagedCopy]) throws {
        for copy in damagedCopies() where copies.contains(copy) { try FileManager.default.removeItem(at: copy.url) }
    }

    // MARK: Files

    /// Renames a file that will not open, under a name that is not taken yet.
    private func setAside(_ file: URL) throws {
        try FileManager.default.moveItem(atPath: file.path, toPath: freeName(file, "damaged")) // fails rather than overwrite
    }

    private func freeName(_ file: URL, _ tag: String) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"; f.locale = Locale(identifier: "en_US_POSIX")
        let name = file.appendingPathExtension("\(tag)-\(f.string(from: .now))").path
        var path = name, n = 1
        while FileManager.default.fileExists(atPath: path) { n += 1; path = "\(name)-\(n)" }
        return path
    }

    private func opens(_ file: URL, _ key: SymmetricKey) -> Bool { (try? read(file, key)) != nil }

    /// Long enough for a vault and with its header. Says nothing about the key.
    private func looksWhole(_ file: URL) -> Bool {
        guard let raw = try? Data(contentsOf: file) else { return false }
        return raw.starts(with: Self.header1) && raw.count > 32 || raw.starts(with: Self.header2) && raw.count > 40
    }

    private typealias Opened = (data: VaultData, counter: UInt64, plain: Data)

    private func read(_ file: URL, _ key: SymmetricKey) throws -> Opened {
        guard let raw = try? Data(contentsOf: file) else { throw VaultError.cannotOpen }
        return try Self.unseal(raw, key)
    }

    private static func seal(_ plain: Data, _ key: SymmetricKey, _ counter: UInt64) throws -> Data {
        let header = header2 + withUnsafeBytes(of: counter.bigEndian) { Data($0) }
        return try header + AES.GCM.seal(plain, using: key, authenticating: header).combined!
    }

    private static func unseal(_ raw: Data, _ key: SymmetricKey) throws -> Opened {
        let header: Data
        var counter: UInt64 = 0
        if raw.starts(with: header1) {
            header = header1
        } else if raw.starts(with: header2), raw.count > 12 {
            header = Data(raw.prefix(12))
            counter = header.dropFirst(4).reduce(0) { $0 << 8 | UInt64($1) }
        } else { throw VaultError.cannotOpen }
        guard let box = try? AES.GCM.SealedBox(combined: raw.dropFirst(header.count)),
              let plain = try? AES.GCM.open(box, using: key, authenticating: header),
              let data = try? JSONDecoder().decode(VaultData.self, from: plain)
        else { throw VaultError.cannotOpen }
        return (data, counter, plain)
    }

    // MARK: Recovery key, shown as groups of hex

    public static func text(for key: SymmetricKey) -> String {
        let hex = key.withUnsafeBytes { $0.map { String(format: "%02X", $0) }.joined() }
        return stride(from: 0, to: hex.count, by: 8).map {
            let s = hex.index(hex.startIndex, offsetBy: $0)
            return String(hex[s..<hex.index(s, offsetBy: 8)])
        }.joined(separator: "-")
    }
    public static func key(from text: String) -> SymmetricKey? {
        let hex = Array(text.uppercased().filter { !$0.isWhitespace && $0 != "-" })
        guard hex.count == 64 else { return nil }
        var bytes: [UInt8] = []
        for i in stride(from: 0, to: 64, by: 2) {
            guard let b = UInt8(String(hex[i...i + 1]), radix: 16) else { return nil }
            bytes.append(b)
        }
        return SymmetricKey(data: bytes)
    }
    /// Whether what the owner typed is the last 8 characters of this key.
    public static func isEnd(_ typed: String, of key: SymmetricKey) -> Bool {
        let plain = typed.uppercased().filter { !$0.isWhitespace && !"-–—".contains($0) }
        return plain == String(text(for: key).suffix(8))
    }

    // MARK: Keychain

    /// The second one holds the new key while the key is being changed.
    private static let account = "vault-key", nextAccount = "vault-key-next"

    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }
    private func hasItem(_ account: String) -> Bool {
        var q = query(account)
        q[kSecReturnAttributes as String] = true
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess
    }
    private func readKey(_ account: String) throws -> SymmetricKey? {
        var q = query(account)
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let d = out as? Data, d.count == 32 else { throw VaultError.keychain(status) }
        return SymmetricKey(data: d)
    }
    /// Changes the item in place or adds it. Never delete then add: a failure between would lose the key.
    private func storeKey(_ key: SymmetricKey, _ account: String) throws {
        let secret = key.withUnsafeBytes { Data($0) }
        var status = SecItemUpdate(query(account) as CFDictionary, [kSecValueData as String: secret] as CFDictionary)
        if status == errSecItemNotFound {
            var q = query(account)
            q[kSecValueData as String] = secret
            q[kSecAttrLabel as String] = "Money Tree vault key"
            q[kSecAttrSynchronizable as String] = false
            status = SecItemAdd(q as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw VaultError.keychain(status) }
    }
    public func deleteKey() { SecItemDelete(query(Self.account) as CFDictionary) }
    private func removeKey(_ account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw VaultError.keychain(status) }
    }
}

/// A file the app could not open and kept.
public struct DamagedCopy: Identifiable, Equatable {
    public let url: URL
    /// When it was last saved.
    public let date: Date?
    public var id: URL { url }
    /// The data as it was before a copy was restored over it, not a damaged file.
    public var beforeRestore: Bool { url.lastPathComponent.contains(".before-restore-") }
    public init(url: URL, date: Date?) { self.url = url; self.date = date }
}
