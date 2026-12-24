import AppKit
import CryptoKit
import Foundation
import MoneyCore

/// Encrypted copies, the lock delay, the lid and the clipboard. Invented data, folders of their own,
/// a Keychain name, settings and a pasteboard of their own.
func privacyChecks(in root: URL, _ check: (String, Bool) -> Void) {
    let fm = FileManager.default
    let service = TestRun.name("privacy"), suite = TestRun.name("privacy.settings")
    func vault(_ name: String) -> Vault { Vault(url: root.appendingPathComponent(name).appendingPathComponent("t.vault"), service: service) }
    let keys = vault("keys")
    keys.deleteKey()
    defer { keys.deleteKey(); try? fm.removeItem(at: root) }

    var old = VaultData(); old.accounts = [Account(name: "Invented", kind: .current)]; old.ignoredSubscriptions = ["OLD"]
    var copied = old; copied.ignoredSubscriptions = ["COPY"]
    func files(_ v: Vault) -> [String: Data] {
        let dir = v.url.deletingLastPathComponent()
        let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        return Dictionary(uniqueKeysWithValues: names.map { ($0, (try? Data(contentsOf: dir.appendingPathComponent($0))) ?? Data()) })
    }
    func refused(_ raw: Data, _ words: String) -> Bool { (try? Vault.openCopy(raw, recoveryKey: words)) == nil }

    do {
        let mine = vault("mine")
        let (_, key) = try mine.open()
        try mine.save(old, key)
        let other = SymmetricKey(size: .bits256)
        let raw = try mine.copyData(copied, other)
        let (inside, opened) = try Vault.openCopy(raw, recoveryKey: Vault.text(for: other))
        check("copy round trip", opened == other && inside.ignoredSubscriptions == ["COPY"]
              && raw.range(of: Data("Invented".utf8)) == nil)
        let before = files(mine)
        var spoiled = raw
        spoiled[spoiled.count - 20] ^= 1
        check("copy: wrong key refused", refused(raw, Vault.text(for: key)) && refused(raw, "not a key"))
        check("copy: damaged or foreign file refused",
              refused(spoiled, Vault.text(for: other)) && refused(Data("not a copy".utf8), Vault.text(for: other))
              && refused(Data(raw.prefix(20)), Vault.text(for: other)) && files(mine) == before)

        let main = try Data(contentsOf: mine.url)
        try mine.replace(with: inside, key)
        let aside = mine.damagedCopies()
        check("restore keeps the old file, listed with the files set aside",
              aside.count == 1 && aside.first?.beforeRestore == true && aside.first.flatMap { try? Data(contentsOf: $0.url) } == main)
        check("restore is saved under the current key, not the copy's",
              (try? mine.load(key).ignoredSubscriptions) == ["COPY"] && (try? mine.load(other)) == nil)
        try mine.deleteDamagedCopies(aside)
        check("the file from before a restore can be deleted like a damaged one", mine.damagedCopies().isEmpty)

        keys.deleteKey()
        let empty = vault("empty")
        let used = try empty.restoreOnEmpty(inside, copyKey: other)
        check("restore on an empty folder takes the copy's key",
              used == other && (try? empty.open().0.ignoredSubscriptions) == ["COPY"])

        // A key is in the Keychain and there are no files: it stays the key.
        let spare = vault("spare")
        let kept = try spare.restoreOnEmpty(inside, copyKey: SymmetricKey(size: .bits256))
        check("restore never replaces a key in the Keychain", kept == other && (try? spare.load(other)) != nil)

        for (name, file) in [("vault", "t.vault"), ("backup", "t.vault.bak"), ("key file", "money.key")] {
            let v = vault("present-" + name)
            let folder = v.url.deletingLastPathComponent()
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("unreadable".utf8).write(to: folder.appendingPathComponent(file))
            let was = files(v)
            var no = false
            do { _ = try v.restoreOnEmpty(inside, copyKey: SymmetricKey(size: .bits256)) }
            catch VaultError.notEmpty { no = true }
            // The Keychain key is still the one from before.
            check("restore with an unreadable \(name) changes nothing",
                  no && files(v) == was && (try? empty.open().1) == other)
        }

        // Two damaged files, and the key still in the Keychain: it stays the key, and both files are kept.
        let hurt = vault("hurt")
        let junk = [Data("broken".utf8), Data("broken too".utf8)]
        try fm.createDirectory(at: hurt.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try junk[0].write(to: hurt.url); try junk[1].write(to: hurt.backupURL)
        let hurtKey = try hurt.restoreOverUnopened(inside, copyKey: SymmetricKey(size: .bits256))
        check("a copy replaces two damaged files, which are kept",
              hurtKey == other && (try? hurt.open().0.ignoredSubscriptions) == ["COPY"]
              && Set(hurt.damagedCopies().compactMap { try? Data(contentsOf: $0.url) }) == Set(junk))
        let readable = files(hurt)
        var stopped = false
        do { _ = try hurt.restoreOverUnopened(old, copyKey: other) } catch VaultError.notEmpty { stopped = true }
        check("but never a file that opens", stopped && files(hurt) == readable)

        // A whole file under a key that is not here, and no key at all: the copy's key becomes the key.
        keys.deleteKey()
        let lost = vault("lost"), fresh = SymmetricKey(size: .bits256)
        try fm.createDirectory(at: lost.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try raw.write(to: lost.url)
        let lostKey = try lost.restoreOverUnopened(old, copyKey: fresh)
        check("a copy replaces a file whose key is lost, which is kept",
              lostKey == fresh && (try? lost.open().0.ignoredSubscriptions) == ["OLD"]
              && lost.damagedCopies().map { try? Data(contentsOf: $0.url) } == [raw])

        // A vault as written before there was lastCopy.
        let shape = vault("shape")
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any] ?? [:]
        json["lastCopy"] = nil
        let header = Data("MTV1".utf8)
        let sealed = try AES.GCM.seal(JSONSerialization.data(withJSONObject: json), using: other, authenticating: header)
        try fm.createDirectory(at: shape.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (header + sealed.combined!).write(to: shape.url)
        let back = try shape.load(other)
        check("opens a vault without lastCopy", back.lastCopy == nil && back.accounts.count == 1)
    } catch { check("copies: \(error.localizedDescription)", false) }

    let now = Date(timeIntervalSinceReferenceDate: 803_000_000)
    var due = old
    let never = due.copyIsDue(now: now)
    due.lastCopy = now.addingTimeInterval(-30 * 86_400)
    let month = due.copyIsDue(now: now)
    due.lastCopy = now.addingTimeInterval(-31 * 86_400)
    check("a copy is due after 30 days, or when there is none",
          never && !month && due.copyIsDue(now: now) && !VaultData().copyIsDue(now: now))
    let day = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 12))!
    check("copy name has the date", CopyFile.name(day) == "Money Tree 2026-12-24.moneytreecopy")

    if let defaults = UserDefaults(suiteName: suite) {
        defer { TestRun.removeSettings("privacy.settings") }
        let settings = PrivacySettings(defaults: defaults)
        check("privacy switches start off and the lock at 5 minutes",
              settings.lockMinutes == 5 && !settings.hideFromCapture && !settings.coverInBackground)
        settings.lockMinutes = 7
        let odd = settings.lockMinutes
        settings.lockMinutes = 1
        check("lock delay is 1, 5 or 15 minutes", odd == 5 && settings.lockMinutes == 1
              && !settings.lockIsDue(idleSince: nil, now: now)
              && !settings.lockIsDue(idleSince: now.addingTimeInterval(-59), now: now)
              && settings.lockIsDue(idleSince: now.addingTimeInterval(-60), now: now))
    } else { check("privacy: settings for the test", false) }

    var lid = LidWatch(closed: false)
    let locks = [false, true, true, false, true].map { lid.justClosed($0) }
    check("locks when the lid closes, once", locks == [false, true, false, false, true])

    // The self-test runs on the main thread.
    let (marked, cleared, left) = MainActor.assumeIsolated {
        let board = NSPasteboard(name: NSPasteboard.Name("pt.henrique.moneytree.selftest.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        KeyClipboard.copy("INVENTED-KEY", to: board)
        let marked = board.string(forType: .string) == "INVENTED-KEY" && board.types?.contains(KeyClipboard.concealed) == true
        KeyClipboard.clear()
        let cleared = board.string(forType: .string) == nil
        KeyClipboard.copy("INVENTED-KEY", to: board)
        board.clearContents()
        board.setString("something else", forType: .string)
        KeyClipboard.clear()
        return (marked, cleared, board.string(forType: .string) == "something else")
    }
    check("a copied key is marked as a secret and cleared", marked && cleared)
    check("something copied later is left alone", left)
}
