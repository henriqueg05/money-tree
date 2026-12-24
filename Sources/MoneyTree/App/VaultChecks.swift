import BankShared
import CryptoKit
import Foundation
import MoneyCore

/// The vault file, the files of older versions and the backup. Invented data only.
func vaultChecks(in dir: URL, _ check: (String, Bool) -> Void) {
    let account = Account(name: "A", kind: .current), day = Statement.date("05-12-2026")!
    var d = VaultData.starter(); d.accounts = [account]
    d.transactions = [Transaction(accountID: account.id, date: day, text: "ORDENADO", cents: 100_000),
                      Transaction(accountID: account.id, date: day, text: "CAFÉ", cents: -120)]

    let v = Vault(url: dir.appendingPathComponent("t.vault"), service: TestRun.name("vault"))
    defer { v.deleteKey(); try? FileManager.default.removeItem(at: dir) }
    do {
        let (_, k) = try v.open()
        try v.save(d, k); try v.save(d, k)
        let (again, _) = try v.open()
        check("vault round trip through the Keychain", again.transactions.count == d.transactions.count)
        var raw = try Data(contentsOf: v.url)
        check("nothing readable in the file", raw.range(of: Data("ORDENADO".utf8)) == nil)
        let words = Vault.text(for: k)
        v.deleteKey()
        do { _ = try v.open(); check("refuses a new key over old data", false) } catch VaultError.missingKey { check("refuses a new key over old data", true) }
        check("wrong recovery key refused", (try? v.recover(with: String(repeating: "0", count: 64))) == nil)
        check("recovery key works", (try? v.recover(with: words.lowercased())) != nil)
        raw[raw.count - 20] ^= 1
        try raw.write(to: v.url)
        check("edited file refused", (try? v.open()) == nil)
    } catch { check("vault: \(error.localizedDescription)", false) }
    check("opens a 0.1 vault", opensVault01(in: dir.appendingPathComponent("v01")))
    check("opens a version 2 vault with nothing pending", opensVault02(in: dir.appendingPathComponent("v02")))
    check("opens a vault from before the bank link with nothing lost", opensVault03(in: dir.appendingPathComponent("v03")))
    check("the bank link fields survive saving", keepsBankFields())
    backupChecks(in: dir.appendingPathComponent("backup"), check)
}

/// A vault exactly as 0.1 wrote it, with invented rows. Written out by hand on purpose:
/// encoding today's VaultData would not notice a change that stops old files from opening.
let vault01 = """
{"version":1,
 "accounts":[{"id":"00000000-0000-0000-0000-0000000000A1","name":"Test bank","kind":"Current","openingCents":10000},
             {"id":"00000000-0000-0000-0000-0000000000A2","name":"Test card","kind":"Credit card","openingCents":0}],
 "categories":[{"id":"00000000-0000-0000-0000-0000000000C1","name":"Food","symbol":"cart","budgetCents":5000,"tax":"General family expenses"},
               {"id":"00000000-0000-0000-0000-0000000000C2","name":"Misc","symbol":"square.grid.2x2"}],
 "transactions":[{"id":"00000000-0000-0000-0000-0000000000B1","accountID":"00000000-0000-0000-0000-0000000000A1","date":800000000,"text":"INVENTED SHOP","cents":-1234,"categoryID":"00000000-0000-0000-0000-0000000000C1","isTransfer":false,"note":"a note"},
                 {"id":"00000000-0000-0000-0000-0000000000B2","accountID":"00000000-0000-0000-0000-0000000000A2","date":800086400.5,"text":"INVENTED MOVE","cents":500,"isTransfer":true,"note":""}],
 "rules":[{"id":"00000000-0000-0000-0000-0000000000D1","contains":"INVENTED","categoryID":"00000000-0000-0000-0000-0000000000C1"}],
 "goals":[{"id":"00000000-0000-0000-0000-0000000000E1","name":"Test goal","targetCents":90000,"savedCents":100,"due":820000000}],
 "holdings":[{"id":"00000000-0000-0000-0000-0000000000F1","name":"Test fund","quantity":9.4,"costCents":98000,"valueCents":112640,"updated":800000000}],
 "ignoredSubscriptions":["INVENTED GYM"]}
"""

/// Seals hand-written JSON the way the app seals a vault, then opens it in a folder of its own.
private func opened(_ json: String, in dir: URL, service: String) -> VaultData? {
    let v = Vault(url: dir.appendingPathComponent("t.vault"), service: service)
    defer { v.deleteKey(); try? FileManager.default.removeItem(at: dir) }
    do {
        let key = SymmetricKey(size: .bits256), header = Data("MTV1".utf8)
        let box = try AES.GCM.seal(Data(json.utf8), using: key, authenticating: header)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try (header + box.combined!).write(to: v.url)
        _ = try v.recover(with: Vault.text(for: key))
        return try v.open().0
    } catch { return nil }
}

private func opensVault01(in dir: URL) -> Bool {
    guard let d = opened(vault01, in: dir, service: TestRun.name("v01")) else { return false }
    return d.version == 1 && d.accounts.map(\.kind) == [.current, .card] && d.accounts.first?.openingCents == 10_000
        && d.categories.map(\.budgetCents) == [5_000, nil] && d.categories.map(\.tax) == [.general, nil]
        && d.transactions.map(\.cents) == [-1_234, 500] && d.transactions.map(\.isTransfer) == [false, true]
        && d.transactions.first?.categoryID == d.categories.first?.id && d.transactions.last?.categoryID == nil
        && d.transactions.first?.note == "a note" && d.transactions.first?.date == Date(timeIntervalSinceReferenceDate: 800_000_000)
        && d.rules.first?.contains == "INVENTED" && d.goals.first?.targetCents == 90_000
        && d.holdings.first?.valueCents == 112_640 && d.ignoredSubscriptions == ["INVENTED GYM"]
}

/// A version 2 vault from before pending rows, written out by hand like the one above.
let vault02 = """
{"version":2,
 "accounts":[{"id":"00000000-0000-0000-0000-0000000000A1","name":"Test bank","kind":"Current","openingCents":-250}],
 "categories":[{"id":"00000000-0000-0000-0000-0000000000C1","name":"Pay","symbol":"arrow.down.circle","role":"income"},
               {"id":"00000000-0000-0000-0000-0000000000C2","name":"Food","symbol":"cart","budgetCents":5000,"tax":"Health"}],
 "transactions":[{"id":"00000000-0000-0000-0000-0000000000B1","accountID":"00000000-0000-0000-0000-0000000000A1","date":800000000,"text":"INVENTED SHOP","cents":-1234,"categoryID":"00000000-0000-0000-0000-0000000000C2","isTransfer":false,"note":"a note"},
                 {"id":"00000000-0000-0000-0000-0000000000B2","accountID":"00000000-0000-0000-0000-0000000000A1","date":800086400,"text":"INVENTED PAY","cents":9000,"isTransfer":true,"note":""}],
 "rules":[{"id":"00000000-0000-0000-0000-0000000000D1","contains":"INVENTED","categoryID":"00000000-0000-0000-0000-0000000000C2"}],
 "goals":[{"id":"00000000-0000-0000-0000-0000000000E1","name":"Test goal","targetCents":90000,"savedCents":100,"due":820000000}],
 "holdings":[{"id":"00000000-0000-0000-0000-0000000000F1","name":"Test fund","quantity":9.4,"costCents":98000,"valueCents":112640,"updated":800000000}],
 "ignoredSubscriptions":["INVENTED GYM"]}
"""

private func opensVault02(in dir: URL) -> Bool {
    guard let d = opened(vault02, in: dir, service: TestRun.name("v02")) else { return false }
    return d.version == 2 && d.accounts.map(\.openingCents) == [-250]
        && d.categories.map(\.role) == [.income, nil] && d.categories.map(\.budgetCents) == [nil, 5_000] && d.categories.last?.tax == .health
        && d.transactions.map(\.cents) == [-1_234, 9_000] && d.transactions.map(\.isTransfer) == [false, true]
        && d.transactions.map(\.text) == ["INVENTED SHOP", "INVENTED PAY"] && d.transactions.first?.note == "a note"
        && d.transactions.first?.categoryID == d.categories.last?.id && d.transactions.first?.date == Date(timeIntervalSinceReferenceDate: 800_000_000)
        && d.transactions.allSatisfy { !$0.isPending && $0.pending == nil && $0.wasPending == nil }
        && d.rules.first?.contains == "INVENTED" && d.goals.first?.savedCents == 100
        && d.holdings.first?.valueCents == 112_640 && d.ignoredSubscriptions == ["INVENTED GYM"]
}

/// A version 2 vault from before the bank link, with pending and settled rows, written out by hand.
let vault03 = """
{"version":2,
 "accounts":[{"id":"00000000-0000-0000-0000-0000000000A1","name":"Test bank","kind":"Current","openingCents":5000},
             {"id":"00000000-0000-0000-0000-0000000000A2","name":"Test savings","kind":"Savings","openingCents":0}],
 "categories":[{"id":"00000000-0000-0000-0000-0000000000C1","name":"Food","symbol":"cart","budgetCents":5000,"tax":"Health"},
               {"id":"00000000-0000-0000-0000-0000000000C2","name":"Pay","symbol":"arrow.down.circle","role":"income"}],
 "transactions":[{"id":"00000000-0000-0000-0000-0000000000B1","accountID":"00000000-0000-0000-0000-0000000000A1","date":800000000,"text":"INVENTED SHOP","cents":-1234,"categoryID":"00000000-0000-0000-0000-0000000000C1","isTransfer":false,"note":"a note","wasPending":"2026-5-9|-1200|INVENTED SHOP"},
                 {"id":"00000000-0000-0000-0000-0000000000B2","accountID":"00000000-0000-0000-0000-0000000000A1","date":800086400,"text":"INVENTED HOLD","cents":-700,"isTransfer":false,"note":"","pending":true},
                 {"id":"00000000-0000-0000-0000-0000000000B3","accountID":"00000000-0000-0000-0000-0000000000A2","date":800172800,"text":"INVENTED MOVE","cents":2500,"isTransfer":true,"note":""}],
 "rules":[{"id":"00000000-0000-0000-0000-0000000000D1","contains":"INVENTED","categoryID":"00000000-0000-0000-0000-0000000000C1"}],
 "goals":[{"id":"00000000-0000-0000-0000-0000000000E1","name":"Test goal","targetCents":90000,"savedCents":100,"due":820000000}],
 "holdings":[{"id":"00000000-0000-0000-0000-0000000000F1","name":"Test fund","quantity":9.4,"costCents":98000,"valueCents":112640,"updated":800000000}],
 "ignoredSubscriptions":["INVENTED GYM"]}
"""

private func opensVault03(in dir: URL) -> Bool {
    guard let d = opened(vault03, in: dir, service: TestRun.name("v03")) else { return false }
    return d.version == 2 && d.accounts.map(\.openingCents) == [5_000, 0] && d.accounts.map(\.kind) == [.current, .savings]
        && d.categories.map(\.role) == [nil, .income] && d.categories.map(\.budgetCents) == [5_000, nil] && d.categories.first?.tax == .health
        && d.transactions.map(\.cents) == [-1_234, -700, 2_500] && d.transactions.map(\.isTransfer) == [false, false, true]
        && d.transactions.map(\.text) == ["INVENTED SHOP", "INVENTED HOLD", "INVENTED MOVE"] && d.transactions.first?.note == "a note"
        && d.transactions.map(\.pending) == [nil, true, nil]
        && d.transactions.map(\.wasPending) == ["2026-5-9|-1200|INVENTED SHOP", nil, nil]
        && d.transactions.first?.categoryID == d.categories.first?.id && d.transactions.first?.date == Date(timeIntervalSinceReferenceDate: 800_000_000)
        && d.rules.first?.contains == "INVENTED" && d.goals.first?.savedCents == 100
        && d.holdings.first?.valueCents == 112_640 && d.ignoredSubscriptions == ["INVENTED GYM"]
}

private func keepsBankFields() -> Bool {
    let account = Account(name: "A", kind: .current), day = Statement.date("05-12-2026")!
    var row = Transaction(accountID: account.id, date: day, text: "LOJA INVENTADA", cents: -100)
    row.bankRef = "invented-ref"; row.fromBank = true
    var d = VaultData(); d.accounts = [account]; d.transactions = [row]
    d.bank = BankState(links: [BankLink(key: "invented-key", name: "Invented", accountID: account.id, bankCents: -250),
                               BankLink(key: "invented-other", name: "Not imported")],
                       lastUpdate: day, consentEnds: Statement.date("05-03-2027")!,
                       questions: [BankQuestion(existing: row.id, row: row)])
    guard let json = try? JSONEncoder().encode(d), let again = try? JSONDecoder().decode(VaultData.self, from: json) else { return false }
    return again.bank == d.bank && again.transactions == d.transactions
}

func upgradeChecks(_ check: (String, Bool) -> Void) {
    func json(_ d: VaultData) -> Data { let e = JSONEncoder(); e.outputFormatting = .sortedKeys; return (try? e.encode(d)) ?? Data() }

    guard let before = try? JSONDecoder().decode(VaultData.self, from: Data(vault01.utf8)) else { return check("upgrade: reads 0.1", false) }
    var d = before
    let ran = d.upgrade()
    check("upgrade keeps the owner's data", ran && d.version == 2 && d.accounts == before.accounts && d.transactions == before.transactions
          && Array(d.categories.prefix(2)) == before.categories && Array(d.rules.prefix(1)) == before.rules
          && d.goals == before.goals && d.holdings == before.holdings && d.ignoredSubscriptions == before.ignoredSubscriptions)
    check("upgrade adds the new categories", ["Casino", "People", "Cash withdrawals", "Bank fees"].allSatisfy { categoryID($0, d) != nil })
    let once = json(d)
    check("a second upgrade changes nothing", !d.upgrade() && json(d) == once)

    let account = Account(name: "A", kind: .current), day = Statement.date("05-12-2026")!
    let raw = ["TRF PT50 0000 0000 1234 5678 9015 4 INVENTADO", "COMPRA 4111111111111234 LOJA INVENTADA", "COMPRA PADARIA EXEMPLO"]
    var old = VaultData(); old.accounts = [account]
    old.transactions = raw.map { Transaction(accountID: account.id, date: day, text: $0, cents: -100) }
    old.upgrade()
    let csv = "Data;Descricao;Valor\n" + raw.map { "05-12-2026;\($0);-1,00\n" }.joined()
    let again = Statement(Data(csv.utf8))!.transactions(account: account.id).found
    check("upgrade hides numbers and labels rows", old.transactions[1].text == "COMPRA •••234 LOJA INVENTADA"
          && old.transactions[2].categoryID == categoryID("Eating out", old))
    check("importing again after the upgrade adds nothing", again.count == 3 && old.merge(again) == 0)

    var v1 = VaultData(); v1.accounts = [account]
    let friends = Category("Friends", "star"), bills = Category("Bills", "bolt")
    v1.categories = [friends, bills]
    v1.rules = [Rule(contains: "TR IPS MARIA", categoryID: friends.id), Rule(contains: "TR IPS ESC", categoryID: friends.id),
                Rule(contains: "PADARIA", categoryID: bills.id), Rule(contains: "TRF 0123456789", categoryID: bills.id)]
    v1.ignoredSubscriptions = ["TR IPS MARIA", "TRF 0123456789"]
    v1.transactions = ["TR-IPS-MARIA INVENTADA SILVA", "TR IPS ESC ONLINE"].map { Transaction(accountID: account.id, date: day, text: $0, cents: -100) }
    v1.upgrade()
    check("old merchant rules and choices carry over", v1.category(for: "TR-IPS-MARIA INVENTADA SILVA") == friends.id
          && v1.category(for: "TR IPS ESC ONLINE") == friends.id && v1.transactions.allSatisfy { $0.categoryID == friends.id }
          && v1.ignoredSubscriptions.contains("MARIA INVENTADA SILVA"))
    check("upgrade never overrides a rule", v1.rules.filter { $0.contains.merchantKey == "PADARIA" }.map(\.categoryID) == [bills.id])
    check("upgrade hides numbers in rules", v1.rules.contains { $0.contains == "TRF •••789" }
          && v1.ignoredSubscriptions.contains("TRF •••789") && !v1.rules.contains { $0.contains.contains("0123456789") })
    check("upgrade gives roles by name", v1.categories.first { $0.id == bills.id }?.role == .bills)
}

/// The damaged-file and backup rules, each in its own folder with invented data.
private func backupChecks(in root: URL, _ check: (String, Bool) -> Void) {
    let service = TestRun.name("backup"), fm = FileManager.default
    let keys = Vault(url: root, service: service)
    defer { keys.deleteKey(); try? fm.removeItem(at: root) }
    var old = VaultData(); old.ignoredSubscriptions = ["OLD"]
    var new = VaultData(); new.ignoredSubscriptions = ["NEW"]
    let junk = Data("MTV1 not a vault".utf8), junk2 = Data("broken too".utf8)

    /// A fresh vault with `old` in the backup and `new` in the main file.
    func make(_ name: String) throws -> (Vault, SymmetricKey) {
        let v = Vault(url: root.appendingPathComponent(name).appendingPathComponent("t.vault"), service: service)
        v.deleteKey()
        let (_, k) = try v.open()
        try v.save(old, k); try v.save(new, k)
        return (v, k)
    }
    func files(_ v: Vault) -> [String: Data] {
        let dir = v.url.deletingLastPathComponent()
        let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        return Dictionary(uniqueKeysWithValues: names.map { ($0, (try? Data(contentsOf: dir.appendingPathComponent($0))) ?? Data()) })
    }
    func keptAside(_ v: Vault, _ bytes: Data) -> Bool { files(v).contains { $0.key.contains(".damaged-") && $0.value == bytes } }
    func cannotOpen(_ work: () throws -> Void) -> Bool {
        do { try work(); return false } catch VaultError.cannotOpen { return true } catch { return false }
    }

    do {
        var (v, k) = try make("restore")
        try junk.write(to: v.url)
        check("damaged file offers the backup", cannotOpen { _ = try v.open() } && v.backupDate(k) != nil)
        let restored = try v.restoreBackup().0, opened = try v.open().0
        check("restore returns the backup", restored.ignoredSubscriptions == ["OLD"] && opened.ignoredSubscriptions == ["OLD"])
        check("restore keeps the damaged file", keptAside(v, junk))
        try v.save(new, k)
        let backup = try? Data(contentsOf: v.backupURL)
        check("backup after a restore is good", v.backupDate(k) != nil && backup != junk)

        (v, k) = try make("both")
        try junk.write(to: v.url); try junk2.write(to: v.backupURL)
        let before = files(v)
        check("two damaged files offer nothing", cannotOpen { _ = try v.open() } && v.backupDate(k) == nil)
        check("failed restore changes nothing", cannotOpen { _ = try v.restoreBackup() } && files(v) == before)

        (v, k) = try make("save")
        try junk.write(to: v.url)
        let good = try Data(contentsOf: v.backupURL)
        try v.save(new, k)
        let after = try? Data(contentsOf: v.backupURL)
        check("save over a damaged file keeps the backup", after == good && keptAside(v, junk))

        (v, k) = try make("missing")
        try fm.removeItem(at: v.url)
        check("missing file with a backup is not a first run", cannotOpen { _ = try v.open() } && !v.exists)
        v.deleteKey()
        var asked = false
        do { _ = try v.open() } catch VaultError.missingKey { asked = true }
        let none = try v.backupDate()
        check("backup alone never gets a new key", asked && none == nil)

        (v, k) = try make("recovery")
        try junk.write(to: v.url)
        v.deleteKey()
        let offered = cannotOpen { _ = try v.recover(with: Vault.text(for: k)) }
        let date = try v.backupDate()
        check("recovery key opens the backup", offered && date != nil)
    } catch { check("backup: \(error.localizedDescription)", false) }
}
