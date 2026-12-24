import CryptoKit
import Foundation
import MoneyCore

/// The key in the chip and the save counter. Invented data, folders of their own, a Keychain
/// name and settings of their own. No enclave key here asks for the owner.
func keyChecks(in root: URL, _ check: (String, Bool) -> Void) {
    let fm = FileManager.default
    let service = TestRun.name("keys"), suite = TestRun.name("keys.settings")
    let chip = KeyChip.enclave(userPresence: false)
    let cleaner = Vault(url: root.appendingPathComponent("t.vault"), service: service)
    guard let settings = UserDefaults(suiteName: suite) else { return check("keys: settings for the test", false) }
    defer { cleaner.deleteKey(); TestRun.removeSettings("keys.settings"); try? fm.removeItem(at: root) }

    var old = VaultData(); old.ignoredSubscriptions = ["OLD"]
    var new = VaultData(); new.ignoredSubscriptions = ["NEW"]
    struct Stop: Error {}

    func folder(_ name: String) -> URL { root.appendingPathComponent(name).appendingPathComponent("t.vault") }
    func plain(_ url: URL) -> Vault { Vault(url: url, service: service) }
    func chipped(_ url: URL, failing step: KeyStep? = nil, with error: Error = Stop()) -> Vault {
        Vault(url: url, service: service, chip: chip, hook: { if $0 == step { throw error } })
    }
    /// The old way: the key in the Keychain, `old` in the backup and `new` in the main file.
    func make(_ name: String) throws -> (URL, SymmetricKey) {
        plain(folder(name)).deleteKey()
        let (_, k) = try plain(folder(name)).open()
        try plain(folder(name)).save(old, k); try plain(folder(name)).save(new, k)
        return (folder(name), k)
    }
    func end(_ k: SymmetricKey) -> String { String(Vault.text(for: k).suffix(8)) }
    /// The same, after the move and with the Keychain item gone.
    func moved(_ name: String) throws -> (URL, SymmetricKey) {
        let (url, k) = try make(name)
        try chipped(url).moveKeyToChip(k)
        _ = try chipped(url).retireKeychainKey(typed: end(k), key: k)
        return (url, k)
    }
    func files(_ url: URL) -> [String: Data] {
        let dir = url.deletingLastPathComponent()
        let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        return Dictionary(uniqueKeysWithValues: names.map { ($0, (try? Data(contentsOf: dir.appendingPathComponent($0))) ?? Data()) })
    }
    func rows(_ v: Vault) -> [String]? { try? v.open().0.ignoredSubscriptions }
    func thrownBy(_ work: () throws -> Void) -> VaultError? {
        do { try work(); return nil } catch let e as VaultError { return e } catch { return nil }
    }
    func missing(_ work: () throws -> Void) -> Bool { if case .missingKey? = thrownBy(work) { return true }; return false }
    func unopened(_ work: () throws -> Void) -> Bool { if case .cannotOpen? = thrownBy(work) { return true }; return false }
    func counter(_ url: URL) -> UInt64 {
        let raw = (try? Data(contentsOf: url)) ?? Data()
        return raw.prefix(12).dropFirst(4).reduce(0) { $0 << 8 | UInt64($1) }
    }

    do {
        if SecureEnclave.isAvailable {
            var (url, k) = try make("happy")
            try chipped(url).moveKeyToChip(k)
            let mode = try fm.attributesOfItem(atPath: chipped(url).keyFileURL.path)[.posixPermissions] as? Int
            let file = try Data(contentsOf: chipped(url).keyFileURL)
            check("key file is private and does not show the key",
                  mode == 0o600 && file.range(of: k.withUnsafeBytes { Data($0) }) == nil)
            check("moving alone keeps the Keychain key, so it can be postponed",
                  plain(url).hasKeychainKey() && rows(plain(url)) == ["NEW"] && rows(chipped(url)) == ["NEW"])

            let before = files(url)
            var refused = true
            let other8 = end(k) == "00000000" ? "11111111" : "00000000"
            for typed in ["", other8, String(end(k).dropFirst()), Vault.text(for: k)] {
                if try chipped(url).retireKeychainKey(typed: typed, key: k) { refused = false }
            }
            check("wrong last 8 characters delete nothing", refused && plain(url).hasKeychainKey() && files(url) == before)

            let low = end(k).lowercased()
            let spaced = " \(low.prefix(4)) -\(low.suffix(4))"
            let retired = try chipped(url).retireKeychainKey(typed: spaced, key: k)
            check("the right characters retire the Keychain key", retired && !plain(url).hasKeychainKey())
            check("the chip alone opens the vault afterwards",
                  rows(chipped(url)) == ["NEW"] && !plain(url).hasKeychainKey() && files(url) == before)
            check("without the chip the key file never leads to a new key",
                  missing { _ = try plain(url).open() } && !plain(url).hasKeychainKey() && files(url) == before)

            for step in [KeyStep.beforeWrite, .afterWrite, .readBack, .beforeDelete] {
                (url, k) = try make("fail-\(step)")
                let v = chipped(url, failing: step)
                var failed = false
                do {
                    try v.moveKeyToChip(k)
                    _ = try v.retireKeychainKey(typed: end(k), key: k)
                } catch { failed = true }
                check("failure at \(step) leaves the old way working",
                      failed && plain(url).hasKeychainKey() && rows(plain(url)) == ["NEW"] && rows(chipped(url)) == ["NEW"])
            }

            (url, k) = try make("swapped")
            try chipped(url).moveKeyToChip(k)
            try Data("not a key file".utf8).write(to: chipped(url).keyFileURL)
            var thrown = false
            do { _ = try chipped(url).retireKeychainKey(typed: end(k), key: k) } catch { thrown = true }
            check("a key file spoiled since the move keeps the Keychain key", thrown && plain(url).hasKeychainKey())
            check("corrupt key file with a Keychain key still opens", rows(chipped(url)) == ["NEW"])
            plain(url).deleteKey()
            var untouched = files(url)
            check("corrupt key file without one asks for the recovery key",
                  missing { _ = try chipped(url).open() } && files(url) == untouched && !plain(url).hasKeychainKey())

            let (other, _) = try moved("other")
            let foreign = try Data(contentsOf: chipped(other).keyFileURL)
            (url, k) = try make("foreign")
            try foreign.write(to: chipped(url).keyFileURL)
            check("another vault's key file with a Keychain key still opens", rows(chipped(url)) == ["NEW"])
            plain(url).deleteKey()
            untouched = files(url)
            check("another vault's key file without one asks for the recovery key",
                  missing { _ = try chipped(url).open() } && files(url) == untouched && !plain(url).hasKeychainKey())

            (url, k) = try moved("gone")
            try fm.removeItem(at: url)
            check("missing file with a backup offers it", unopened { _ = try chipped(url).open() } && !plain(url).hasKeychainKey())
            let restored = try chipped(url).restoreBackup().0.ignoredSubscriptions
            check("the backup is restored through the chip", restored == ["OLD"] && rows(chipped(url)) == ["OLD"])
            try fm.removeItem(at: url); try fm.removeItem(at: chipped(url).backupURL)
            untouched = files(url)
            check("a key file alone never gets a new key",
                  missing { _ = try chipped(url).open() } && missing { _ = try plain(url).open() }
                  && !plain(url).hasKeychainKey() && files(url) == untouched)

            (url, k) = try moved("cancel")
            untouched = files(url)
            var cancelled = false
            if case .cancelled? = thrownBy({ _ = try chipped(url, failing: .chipOpen, with: VaultError.cancelled).open() }) { cancelled = true }
            check("a refused chip stays locked and changes nothing", cancelled && files(url) == untouched && !plain(url).hasKeychainKey())

            (url, k) = try moved("recovery")
            try Data("spoiled".utf8).write(to: chipped(url).keyFileURL)
            untouched = files(url)
            let wrong = String(repeating: "0", count: 64)
            check("wrong recovery key changes nothing",
                  (try? chipped(url).recover(with: wrong)) == nil && files(url) == untouched && !plain(url).hasKeychainKey())
            let again = try chipped(url).recover(with: Vault.text(for: k)).0.ignoredSubscriptions
            check("recovery key rebuilds the key file",
                  again == ["NEW"] && !plain(url).hasKeychainKey() && rows(chipped(url)) == ["NEW"])

            for step in [KeyStep.beforeWrite, .afterWrite, .readBack, .beforeDelete] {
                (url, k) = try moved("recover-\(step)")
                try fm.removeItem(at: chipped(url).keyFileURL)
                _ = try chipped(url, failing: step).recover(with: Vault.text(for: k))
                check("recovery failing at \(step) keeps the key in the Keychain",
                      plain(url).hasKeychainKey() && rows(plain(url)) == ["NEW"])
            }

            (url, k) = try moved("recover-backup")
            try fm.removeItem(at: chipped(url).keyFileURL)
            try Data("broken".utf8).write(to: url)
            let offered = unopened { _ = try chipped(url).recover(with: Vault.text(for: k)) }
            let date = try chipped(url).backupDate()
            check("recovery key that opens only the backup is kept", offered && !plain(url).hasKeychainKey() && date != nil)

            (url, k) = try make("mtv1")
            let header = Data("MTV1".utf8)
            let one = try header + AES.GCM.seal(JSONEncoder().encode(old), using: k, authenticating: header).combined!
            try one.write(to: url)
            check("an MTV1 file opens with the Keychain key", rows(plain(url)) == ["OLD"])
            try chipped(url).moveKeyToChip(k)
            _ = try chipped(url).retireKeychainKey(typed: end(k), key: k)
            let kept = try Data(contentsOf: url)
            check("an MTV1 file opens through the chip, unchanged", rows(chipped(url)) == ["OLD"] && kept == one)
        } else {
            print("skipped: no Secure Enclave here, the key file checks did not run")
        }

        let (url, k) = try make("plain")
        check("without a chip nothing changes: Keychain only, no key file",
              rows(plain(url)) == ["NEW"] && plain(url).hasKeychainKey() && !fm.fileExists(atPath: plain(url).keyFileURL.path))

        let v = Vault(url: url, service: service, seen: settings)
        try v.save(new, k)
        let good = try Data(contentsOf: url)
        check("the counter grows with every save", good.starts(with: Data("MTV2".utf8)) && counter(url) == 3)
        var edited = good; edited[11] ^= 1
        try edited.write(to: url)
        check("edited counter refused", unopened { _ = try v.load(k) })
        edited = good; edited[3] = UInt8(ascii: "1")
        try edited.write(to: url)
        check("edited header refused", unopened { _ = try v.load(k) })
        try good.write(to: url)
        check("the current file is not an older copy", !v.noteOpened(k))
        try v.save(old, k)
        try good.write(to: url)
        check("an older copy is noticed, again and again", v.noteOpened(k) && v.noteOpened(k))
        try v.save(new, k)
        check("after the next save it is not", !v.noteOpened(k) && counter(url) == 5)
        try Data("broken".utf8).write(to: url)
        _ = try v.restoreBackup()
        check("a restored backup counts as older", v.noteOpened(k))
        let header = Data("MTV1".utf8)
        try (header + AES.GCM.seal(JSONEncoder().encode(old), using: k, authenticating: header).combined!).write(to: url)
        check("an MTV1 file after an MTV2 one counts as older", v.noteOpened(k))
    } catch { check("keys: \(error.localizedDescription)", false) }
    changeChecks(in: root.appendingPathComponent("change"), settings, check)
}

/// Changing the key: every step made to fail, and a crash between each two.
private func changeChecks(in root: URL, _ settings: UserDefaults, _ check: (String, Bool) -> Void) {
    let fm = FileManager.default
    let service = TestRun.name("change")
    let main = "vault-key", waiting = "vault-key-next"
    struct Stop: Error {}

    // The Keychain, only ever under this test's own name.
    func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
    func item(_ account: String) -> Data? {
        var q = query(account); q[kSecReturnData as String] = true
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }
    func setItem(_ account: String, _ value: Data?) {
        SecItemDelete(query(account) as CFDictionary)
        guard let value else { return }
        var q = query(account); q[kSecValueData as String] = value
        SecItemAdd(q as CFDictionary, nil)
    }
    defer { setItem(main, nil); setItem(waiting, nil) }

    var older = VaultData(); older.ignoredSubscriptions = ["OLD"]
    var newer = VaultData(); newer.ignoredSubscriptions = ["NEW"]

    /// Everything a crash leaves behind: the files and both Keychain items.
    struct State: Equatable { var files: [String: Data], item: Data?, waiting: Data? }
    func state(_ url: URL) -> State {
        let dir = url.deletingLastPathComponent()
        let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        let files = names.map { ($0, (try? Data(contentsOf: dir.appendingPathComponent($0))) ?? Data()) }
        return State(files: Dictionary(uniqueKeysWithValues: files), item: item(main), waiting: item(waiting))
    }
    var folders = 0
    /// Puts such a state into a folder of its own.
    func put(_ s: State) throws -> URL {
        folders += 1
        let dir = root.appendingPathComponent("\(folders)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, data) in s.files { try data.write(to: dir.appendingPathComponent(name)) }
        setItem(main, s.item); setItem(waiting, s.waiting)
        return dir.appendingPathComponent("t.vault")
    }
    func bytes(_ k: SymmetricKey) -> Data { k.withUnsafeBytes { Data($0) } }
    func thrownBy(_ work: () throws -> Void) -> VaultError? {
        do { try work(); return nil } catch let e as VaultError { return e } catch { return nil }
    }
    func missing(_ work: () throws -> Void) -> Bool { if case .missingKey? = thrownBy(work) { return true }; return false }
    func damaged(_ work: () throws -> Void) -> Bool { if case .cannotOpen? = thrownBy(work) { return true }; return false }

    /// The four ways the key can be kept before the change.
    enum Start: String, CaseIterable { case chip = "chip", both = "chip and Keychain", notYet = "Keychain, before the chip", keychain = "Keychain" }

    func run(_ start: Start) throws {
        let chip: KeyChip = start == .keychain ? .keychain : .enclave(userPresence: false)
        func vault(_ url: URL, hook: ((KeyStep) throws -> Void)? = nil) -> Vault { Vault(url: url, service: service, chip: chip, hook: hook) }
        let name = "change key, \(start.rawValue): "

        // The old key everywhere, `older` in the backup and `newer` in the main file.
        let first = try put(State(files: [:], item: nil, waiting: nil))
        let plain = Vault(url: first, service: service)
        let (_, old) = try plain.open()
        try plain.save(older, old); try plain.save(newer, old)
        if start == .chip || start == .both { try vault(first).moveKeyToChip(old) }
        if start == .chip { setItem(main, nil) }
        let before = state(first)
        let new = SymmetricKey(size: .bits256)

        /// Opens with this key alone: vault, backup and key store agree, and nothing is left waiting.
        func settled(_ url: URL, _ key: SymmetricKey, not other: SymmetricKey) -> Bool {
            let v = vault(url), now = state(url)
            guard let (data, k) = try? v.open(), k == key, data.ignoredSubscriptions == ["NEW"] else { return false }
            guard !v.keyChangePending, v.backupDate(key) != nil, v.backupDate(other) == nil, (try? v.load(other)) == nil else { return false }
            guard now.waiting == nil, now.item != bytes(other) else { return false }
            return Set(now.files.keys).isSubset(of: ["t.vault", "t.vault.bak", "money.key"])
        }

        // It works, and a picture is taken at every step on the way.
        var pictures: [(step: KeyStep, state: State)] = []
        let clean = try vault(first, hook: { step in
            if step != .chipOpen { pictures.append((step, state(first))) }
        }).changeKey(from: old, to: new)
        let after = state(first)
        check(name + "the new key opens the vault and its backup, the old one nothing", clean && settled(first, new, not: old))
        check(name + "kept in one place only",
              start == .keychain ? after.item == bytes(new) && after.files["money.key"] == nil : after.item == nil && after.files["money.key"] != nil)
        let steps: [KeyStep] = [.changeStart, .keyStaged, .fileStaged, .swapped, .backupRenewed, start == .keychain ? .keyPlaced : .oldItemGone]
        check(name + "every step was seen", pictures.map(\.step) == steps)
        check(name + "the old recovery key is refused", (try? vault(first).recover(with: Vault.text(for: old))) == nil && state(first) == after)
        try vault(first).save(newer, new)
        check(name + "saving goes on under the new key", settled(first, new, not: old))

        // The old files put back beside the new key store: only the old recovery key opens them.
        var copied = after
        copied.files["t.vault"] = before.files["t.vault"]; copied.files["t.vault.bak"] = before.files["t.vault.bak"]
        let copy = try put(copied)
        check(name + "an earlier copy asks for the old recovery key", missing { _ = try vault(copy).open() } && state(copy) == copied)
        check(name + "and opens with it", (try? vault(copy).recover(with: Vault.text(for: old)).0.ignoredSubscriptions) == ["NEW"])

        // Neither file is a vault any more: damaged, not a question for a key.
        var broken = after
        broken.files["t.vault"] = Data("broken".utf8); broken.files["t.vault.bak"] = Data("broken too".utf8)
        let lost = try put(broken)
        check(name + "two damaged files are called damaged", damaged { _ = try vault(lost).open() } && state(lost) == broken)

        // A crash at each step.
        for (step, picture) in pictures {
            let swapped = ![KeyStep.changeStart, .keyStaged, .fileStaged].contains(step)
            let right = swapped ? new : old, wrong = swapped ? old : new
            var url = try put(picture)
            var opened = try? vault(url).open()
            check(name + "after a crash at \(step) the data opens", opened?.1 == right && opened?.0.ignoredSubscriptions == ["NEW"])
            check(name + "after a crash at \(step) opening changes nothing", state(url) == picture)
            try vault(url).settleKeyChange(right)
            check(name + "after a crash at \(step) it is \(swapped ? "finished" : "undone")", settled(url, right, not: wrong))
            if !swapped {
                let now = state(url)
                check(name + "after a crash at \(step) all is as it was", now == before)
            }

            // The same, and the half-written files of a power cut. They are never used.
            var torn = picture
            for file in ["t.vault.new", "t.vault.next.new", "t.vault.bak.next", "t.vault.bak.next.new", "money.key.new", "money.key.next.new"] {
                torn.files[file] = Data("half".utf8)
            }
            url = try put(torn)
            opened = try? vault(url).open()
            check(name + "half-written files at \(step) do no harm", opened?.1 == right)
            try vault(url).settleKeyChange(right)
            check(name + "half-written files at \(step) are removed", settled(url, right, not: wrong))

            // The same, and the main file spoiled: the backup still opens at every step.
            var spoiled = picture
            spoiled.files["t.vault"] = Data("broken".utf8)
            url = try put(spoiled)
            let offered = damaged { _ = try vault(url).open() }
            let restored = try? vault(url).restoreBackup()
            if let k = restored?.1 { try vault(url).settleKeyChange(k) }
            check(name + "with the main file spoiled at \(step) the backup still opens",
                  offered && restored != nil && !vault(url).keyChangePending && (try? vault(url).open().1) == restored?.1)

            // A failure instead of a crash.
            url = try put(before)
            var failed = false, tidy = false
            do {
                tidy = try vault(url, hook: { if $0 == step { throw Stop() } }).changeKey(from: old, to: new)
            } catch { failed = true }
            if swapped {
                check(name + "failure at \(step) counts as changed", !failed && !tidy && (try? vault(url).open().1) == new)
                let more = try vault(url).settleKeyChange(new)
                check(name + "failure at \(step) is finished at the next unlock", more && settled(url, new, not: old))
            } else {
                check(name + "failure at \(step) leaves everything as it was", failed && state(url) == before && settled(url, old, not: new))
            }
        }

        // A wrong key changes nothing.
        var url = try put(before)
        check(name + "not from a wrong key", damaged { _ = try vault(url).changeKey(from: new, to: old) } && state(url) == before)

        // A backup nobody can open is kept under another name, and goes only when asked for.
        var bad = before
        bad.files["t.vault.bak"] = Data("broken".utf8)
        url = try put(bad)
        _ = try vault(url).changeKey(from: old, to: new)
        let kept = vault(url).damagedCopies()
        check(name + "a damaged backup is kept and a good one made",
              kept.count == 1 && (try? Data(contentsOf: kept[0].url)) == Data("broken".utf8) && vault(url).backupDate(new) != nil)
        try vault(url).deleteDamagedCopies([])
        try vault(url).deleteDamagedCopies([DamagedCopy(url: url, date: nil), DamagedCopy(url: vault(url).backupURL, date: nil)])
        check(name + "only damaged copies he said yes to can be deleted", vault(url).damagedCopies() == kept && vault(url).exists && vault(url).backupDate(new) != nil)
        try vault(url).deleteDamagedCopies(kept)
        check(name + "and then they are", vault(url).damagedCopies().isEmpty && settled(url, new, not: old))

        guard start != .keychain else { return }

        // The chip fails or the owner refuses, at the first and at the second time it is needed.
        for error in [Stop() as Error, VaultError.cancelled] {
            for time in 1...2 {
                url = try put(before)
                var count = 0, thrown = false, tidy = true
                do {
                    tidy = try vault(url, hook: { step in
                        guard step == .chipOpen else { return }
                        count += 1
                        if count == time { throw error }
                    }).changeKey(from: old, to: new)
                } catch { thrown = true }
                if time == 1 {
                    check(name + "chip failing before the swap (\(error)) changes nothing", thrown && state(url) == before)
                } else {
                    check(name + "chip failing after the swap (\(error)) loses nothing", !thrown && !tidy && (try? vault(url).open().1) == new)
                    try vault(url).settleKeyChange(new)
                    check(name + "and is finished later (\(error))", settled(url, new, not: old))
                }
            }
        }

        // The waiting key spoiled right after the swap: the new recovery key is asked for, the backup not offered.
        var spoiled = pictures[3].state
        spoiled.files["money.key.next"] = Data("spoiled".utf8)
        url = try put(spoiled)
        check(name + "an unreadable waiting key asks for the recovery key", missing { _ = try vault(url).open() } && state(url) == spoiled)
        _ = try vault(url).recover(with: Vault.text(for: new))
        try vault(url).settleKeyChange(new)
        try vault(url).deleteDamagedCopies(vault(url).damagedCopies())
        check(name + "and the new one opens it", settled(url, new, not: old))
    }

    do {
        for start in Start.allCases {
            if start == .keychain || SecureEnclave.isAvailable { try run(start) }
            else { print("skipped: no Secure Enclave here, change key with \(start.rawValue) did not run") }
        }

        // The counter goes on, and a file in the first format is changed too.
        let url = try put(State(files: [:], item: nil, waiting: nil))
        let v = Vault(url: url, service: service, seen: settings)
        let (_, old) = try v.open()
        let header = Data("MTV1".utf8)
        try (header + AES.GCM.seal(JSONEncoder().encode(older), using: old, authenticating: header).combined!).write(to: url)
        let new = SymmetricKey(size: .bits256)
        let clean = try v.changeKey(from: old, to: new)
        let raw = try Data(contentsOf: url)
        check("change key: an MTV1 file with no backup becomes MTV2 and gets one",
              clean && raw.starts(with: Data("MTV2".utf8)) && (try? v.open().0.ignoredSubscriptions) == ["OLD"] && v.backupDate(new) != nil)
        check("change key: the changed file is not an older copy", !v.noteOpened(new))
        let end = String(Vault.text(for: new).suffix(8)), other = end == "00000000" ? "11111111" : "00000000"
        check("change key: only the end of the new key confirms it",
              Vault.isEnd(" \(end.lowercased().prefix(4)) - \(end.suffix(4))", of: new)
              && !["", other, String(end.dropFirst()), Vault.text(for: new)].contains { Vault.isEnd($0, of: new) })
    } catch { check("change key: \(error.localizedDescription)", false) }
}
