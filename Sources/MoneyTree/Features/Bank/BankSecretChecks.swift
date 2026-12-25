import BankShared
import CryptoKit
import Foundation
import MoneyCore

/// Stands in for the helper and its old Keychain item. All of it invented.
private final class FakeLink: BankLinking, @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [String] = []
    private var stopped = false
    var old: BankRecord?
    var refusesRead = false
    var refusesDelete = false
    /// Keeps an update waiting until it is cancelled, then answers anyway.
    var holds = false
    /// Looked at when the old item is about to go, and when a session is about to end.
    var atRemove: (() -> Void)?
    var atDisconnect: (() -> Void)?

    var asked: [String] { lock.withLock { seen } }
    var wasStopped: Bool { lock.withLock { stopped } }
    func forget() { lock.withLock { seen = [] } }
    private func note(_ what: String) { lock.withLock { seen.append(what) } }

    private func pass<V: Codable, T: Codable>(_ reply: BankReply<V>) throws -> BankReply<T> {
        try JSONDecoder().decode(BankReply<T>.self, from: JSONEncoder().encode(reply))
    }

    func send<T: Codable & Sendable>(_ request: BankRequest, record: BankRecord?) async throws -> BankReply<T> {
        let refused = BankFailure(code: .keychain, message: "The Keychain did not allow this (error -1).")
        let status = BankStatus(hasKey: record != nil, connected: record?.sessionID != nil)
        switch request {
        case .status:
            note("status")
            return try pass(BankReply(value: status))
        case .oldItem:
            note("oldItem")
            if refusesRead { return try pass(BankReply<Bool>(failure: refused)) }
            return try pass(BankReply(value: old != nil, record: old))
        case .removeOldItem:
            note("removeOldItem")
            atRemove?()
            if refusesDelete { return try pass(BankReply<Bool>(failure: refused)) }
            old = nil
            return try pass(BankReply(value: true))
        case .fetch:
            note("fetch")
            var changed = record
            if holds {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                lock.withLock { stopped = Task.isCancelled }
                changed?.sessionID = "LATE-SESSION"
            }
            return try pass(BankReply(value: BankFetch(accounts: [], status: status), record: changed))
        case .setUp(let id, _):
            note("setUp")
            return try pass(BankReply(value: status, record: BankRecord(appID: id, key: Data("new".utf8)), retired: record))
        case .disconnect:
            note("disconnect")
            atDisconnect?()
            return try pass(BankReply(value: BankDisconnection(endedAtBank: true)))
        case .beginAuthorization, .finishAuthorization:
            throw BankFailure(code: .badResponse, message: "Not in these checks.")
        }
    }
}

private let markers = ["SECRET-APP", "SECRET-SESSION", "SECRET-UID", "SECRET-KEY"]

private func invented() -> BankRecord {
    var record = BankRecord(appID: "SECRET-APP", key: Data("SECRET-KEY".utf8))
    record.sessionID = "SECRET-SESSION"
    record.accounts = [StoredAccount(uid: "SECRET-UID", hash: "hash", name: "Conta", ibanTail: "123")]
    return record
}

private func secrets(of data: VaultData?) -> BankSecrets? {
    (try? data?.sections.value(BankSecrets.self, for: BankSecrets.section)) ?? nil
}

/// Lets the app's tasks run until `done`.
@MainActor private func pump(_ seconds: Double = 3, until done: () -> Bool) {
    let end = Date.now.addingTimeInterval(seconds)
    while !done(), Date.now < end { RunLoop.main.run(until: Date.now.addingTimeInterval(0.01)) }
}

/// An open app over a vault of its own in a temporary folder.
@MainActor private struct Bench {
    let folder: URL
    let vault: Vault
    let key = SymmetricKey(size: .bits256)
    let link = FakeLink()
    let store: Store
    let rows: Int

    init(_ dir: URL, _ name: String, old: BankRecord?) throws {
        folder = dir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        vault = Vault(url: folder.appendingPathComponent("t.vault"), service: TestRun.name("secrets-\(name)"))
        var data = VaultData.starter()
        let account = Account(name: "A", kind: .current)
        data.accounts = [account]
        data.merge([Transaction(accountID: account.id, date: .now, text: "INVENTED ROW", cents: -100)])
        rows = data.transactions.count
        try vault.save(data, key)
        link.old = old
        store = Store(bank: link, defaults: UserDefaults(suiteName: TestRun.name("secrets"))!, vault: vault)
    }

    /// Unlocks and waits for what follows.
    func open() {
        link.forget()
        store.recover(Vault.text(for: key))
        pump(0.3) { false }
        pump { !store.bankBusy }
    }

    var saved: VaultData? { try? vault.load(key) }
    var backup: VaultData? { try? Vault(url: vault.backupURL, service: vault.service).load(key) }
    var kept: BankSecrets? { secrets(of: saved) }
    /// The file opens and holds every row.
    var intact: Bool { saved?.transactions.count == rows && store.data.transactions.count == rows }

    func remove() {
        store.lock()
        vault.deleteKey()
        try? FileManager.default.removeItem(at: folder)
    }
}

/// Where the bank's secrets are kept, how they get there, and where they never show.
@MainActor func bankSecretChecks(in dir: URL, _ check: (String, Bool) -> Void) {
    defer { TestRun.removeSettings("secrets") }
    do {
        let record = invented()

        let older = try Bench(dir, "older", old: nil)
        defer { older.remove() }
        check("an older vault has no bank section", older.saved?.sections.contains(BankSecrets.section) == false)
        older.open()
        check("an older vault opens, and finding no old item is remembered",
              older.store.phase == .open && older.intact && older.kept == BankSecrets(record: nil, oldGone: true))
        older.store.lock(); older.open()
        check("the old item is not looked for twice", older.link.asked.isEmpty)

        let move = try Bench(dir, "move", old: record)
        defer { move.remove() }
        var safe = false
        move.link.atRemove = { [vault = move.vault, key = move.key] in
            let main = secrets(of: try? vault.load(key))
            let bak = secrets(of: try? Vault(url: vault.backupURL, service: vault.service).load(key))
            safe = main?.record == record && bak?.record == record
        }
        move.open()
        check("the old item moves into the vault and its backup before it is deleted",
              safe && move.link.old == nil && move.kept == BankSecrets(record: record, oldGone: true)
              && secrets(of: move.backup)?.record == record && move.intact)

        let read = try Bench(dir, "read", old: record)
        defer { read.remove() }
        read.link.refusesRead = true
        read.open()
        check("a refused old item is told in plain words and stays",
              read.store.bankProblem?.code == .keychain && read.store.bankProblem?.message.contains("connected again") == true
              && read.link.old == record && read.kept == nil && read.intact && !read.link.asked.contains("removeOldItem"))
        read.link.refusesRead = false
        read.store.lock(); read.open()
        check("and is moved at the next unlock", read.kept == BankSecrets(record: record, oldGone: true) && read.intact)

        let save = try Bench(dir, "save", old: record)
        defer { save.remove() }
        func writable(_ yes: Bool) {
            try? FileManager.default.setAttributes([.posixPermissions: yes ? 0o700 : 0o500], ofItemAtPath: save.folder.path)
        }
        save.store.bankHook = { if $0 == .saving { writable(false) } }
        save.open()
        writable(true)
        check("a failed save keeps the old item, the rows and the bank link",
              save.link.old == record && save.kept == nil && save.intact && !save.link.asked.contains("removeOldItem")
              && save.store.bankOldRecord == record)
        save.store.bankHook = nil
        save.store.lock(); save.open()
        check("and the move is made at the next unlock",
              save.link.old == nil && save.kept == BankSecrets(record: record, oldGone: true) && save.intact)

        let verify = try Bench(dir, "verify", old: record)
        defer { verify.remove() }
        let plain = verify.saved
        verify.store.bankHook = { [vault = verify.vault, key = verify.key] in
            if $0 == .checking, let plain { try? vault.save(plain, key) }
        }
        verify.open()
        check("a file that does not read back keeps the old item and the rows",
              verify.link.old == record && !verify.link.asked.contains("removeOldItem") && verify.intact)
        verify.store.bankHook = nil
        verify.store.lock(); verify.open()
        check("and is moved again", verify.link.old == nil && verify.kept?.record == record && verify.intact)

        let stuck = try Bench(dir, "delete", old: record)
        defer { stuck.remove() }
        stuck.link.refusesDelete = true
        stuck.open()
        check("a failed delete keeps the old item and the vault's copy",
              stuck.link.old == record && stuck.kept == BankSecrets(record: record, oldGone: false) && stuck.intact)
        stuck.link.refusesDelete = false
        stuck.link.old = BankRecord(appID: "another", key: Data())
        stuck.store.lock(); stuck.open()
        check("the delete is tried again, and the old item never replaces the vault's record",
              stuck.link.old == nil && stuck.kept == BankSecrets(record: record, oldGone: true)
              && !stuck.link.asked.contains("oldItem") && stuck.intact)

        let gone = try Bench(dir, "disconnect", old: record)
        defer { gone.remove() }
        gone.link.refusesDelete = true
        gone.open()
        var done = false
        Task { await gone.store.disconnectBank(); done = true }
        pump { done }
        check("disconnecting leaves an empty section, also in the backup",
              gone.kept == BankSecrets(record: nil, oldGone: false) && secrets(of: gone.backup)?.record == nil
              && gone.store.disconnected == true && gone.intact)
        gone.link.refusesDelete = false
        gone.store.lock(); gone.open()
        check("a disconnected bank is never imported again",
              gone.link.old == nil && gone.kept == BankSecrets(record: nil, oldGone: true) && !gone.link.asked.contains("oldItem"))

        let locked = try Bench(dir, "lock", old: record)
        defer { locked.remove() }
        locked.open()
        done = false
        Task { await locked.store.testBank(); done = true }
        pump { done }
        check("an update is counted once", locked.kept?.record?.accounts.first?.updates.count == 1)
        locked.link.holds = true
        locked.link.forget()
        done = false
        Task { await locked.store.testBank(); done = true }
        pump { locked.link.asked.contains("fetch") }
        locked.store.lock()
        pump { done }
        check("locking cancels the request, and a late reply saves nothing",
              done && locked.link.wasStopped && locked.kept?.record?.sessionID == "SECRET-SESSION" && locked.store.bankTest == nil)
        check("an update cut short still counts", locked.kept?.record?.accounts.first?.updates.count == 2)

        let replaced = try Bench(dir, "replace", old: record)
        defer { replaced.remove() }
        replaced.open()
        var newFirst = false
        replaced.link.atDisconnect = { [vault = replaced.vault, key = replaced.key] in
            newFirst = secrets(of: try? vault.load(key))?.record?.appID == "new-app"
        }
        done = false
        Task { _ = await replaced.store.setUpBank(applicationID: "new-app", pem: Data()); done = true }
        pump { done }
        check("a replaced session ends only after the new record is saved",
              newFirst && replaced.link.asked.contains("disconnect"))

        // Dates as the helper makes them, with fractions of a second. One that changed on the way
        // to the file would keep the old item for ever.
        func dated(_ time: Date) -> BankRecord {
            var made = record
            made.accounts[0].updates = [time.addingTimeInterval(-3600.000_001), time]
            made.validUntil = time.addingTimeInterval(7_776_000.1)
            made.waitUntil = time.addingTimeInterval(21_600)
            made.pendingValidUntil = Date(timeIntervalSince1970: time.timeIntervalSince1970.rounded())
            return made
        }
        var exact = true
        for i in 0..<2000 {
            let made = dated(Date().addingTimeInterval(Double(i) * 1.000_000_7))
            var data = VaultData()
            try data.sections.set(BankSecrets(record: made, oldGone: false), for: BankSecrets.section)
            let read = try JSONDecoder().decode(VaultData.self, from: JSONEncoder().encode(data))
            let sent = try JSONDecoder().decode(BankRecord.self, from: JSONEncoder().encode(made))
            exact = exact && secrets(of: read)?.record == made && sent == made
        }
        check("dates with fractions of a second stay the same in the file and on the way", exact)

        let times = dated(Date())
        let moved = try Bench(dir, "dates", old: times)
        defer { moved.remove() }
        moved.open()
        check("a record with dates moves and the old item is deleted",
              moved.link.old == nil && moved.kept == BankSecrets(record: times, oldGone: true) && moved.intact)
        moved.store.lock()
        check("a locked app holds no bank secrets", moved.store.data.sections.isEmpty
              && moved.store.bankOldRecord == nil && moved.store.bankCancel == nil)

        let again = try Bench(dir, "again", old: record)
        defer { again.remove() }
        again.link.refusesRead = true
        again.open()
        var connected = false
        Task { connected = await again.store.setUpBank(applicationID: "new-app", pem: Data()) }
        pump { connected }
        check("after a refused old item the bank can be connected again",
              connected && again.kept?.record?.appID == "new-app" && again.link.old == record)
        again.store.lock(); again.open()
        check("and the old item then goes without replacing the new connection",
              again.link.old == nil && again.kept?.record?.appID == "new-app" && again.kept?.oldGone == true
              && !again.link.asked.contains("oldItem") && again.intact)

        let shown = try Bench(dir, "hidden", old: record)
        defer { shown.remove() }
        shown.open()
        let data = shown.store.data
        let held = secrets(of: data)
        var text = ["\(data)", String(reflecting: data), "\(data.sections)", "\(String(describing: data.sections.raw(for: BankSecrets.section)))",
                    "\(String(describing: held))", "\(record)", String(reflecting: record), "\(record.accounts)",
                    "\(BankRequest.setUp(applicationID: "SECRET-APP", pem: Data("SECRET-KEY".utf8)))"].joined(separator: "\n")
        dump(data, to: &text); dump(data.sections, to: &text); dump(held, to: &text); dump(record, to: &text)
        let reply = BankReply<Bool>(record: record, retired: record)
        text += "\(reply)" + String(reflecting: reply)
        dump(reply, to: &text)
        check("printing or dumping never shows the bank secrets",
              held?.record == record && text.contains("hidden") && !text.contains("sessionID")
              && markers.allSatisfy { !text.contains($0) })
        let csv = shown.store.exportCSV()
        check("the CSV export holds no bank secrets", csv.contains("INVENTED ROW") && markers.allSatisfy { !csv.contains($0) })

        var copy = data
        var other = record
        other.appID = "from-the-copy"
        try copy.sections.set(BankSecrets(record: other, oldGone: false), for: BankSecrets.section)
        shown.store.restoreCopy(copy, key: shown.key) { _ in }
        check("restoring a copy keeps this vault's bank connection", shown.kept == BankSecrets(record: record, oldGone: true))
        older.store.lock(); older.open()
        older.store.restoreCopy(copy, key: older.key) { _ in }
        check("restoring never takes a bank connection from a copy", older.kept == BankSecrets(record: nil, oldGone: true))
    } catch { check("bank secrets: \(error.localizedDescription)", false) }
}
