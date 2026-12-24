import CryptoKit
import Foundation
import MoneyCore

/// What is kept follows each change, and the times with 20 000 invented rows are printed.
@MainActor func transactionsChecks(in dir: URL, _ check: (String, Bool) -> Void) {
    let service = TestRun.name("rows")
    let v = Vault(url: dir.appendingPathComponent("t.vault"), service: service)
    defer { v.deleteKey(); TestRun.removeSettings("rows"); try? FileManager.default.removeItem(at: dir) }

    let store = Store(bank: QuietBank(), defaults: UserDefaults(suiteName: service)!, vault: v)
    store.openDemo()
    let account = store.data.accounts[0]
    let before = (store.derived.netWorthCents, store.derived.month(.now).spent, store.derived.rows(.init()).count)
    store.change { $0.transactions.append(Transaction(accountID: account.id, date: .now, text: "COMPRA INVENTADA NOVA", cents: -123)) }
    check("totals, balances and rows follow each change",
          store.derived.netWorthCents == before.0 - 123 && store.derived.month(.now).spent == before.1 + 123
          && store.derived.rows(.init()).count == before.2 + 1
          && store.derived.balance(account.id).all == store.data.balance(account)
          && store.derived.balance(account.id).booked == store.data.bookedBalance(account)
          && store.derived.rows(.init(search: "INVENTADA NOVA")).count == 1)
    store.lock()
    check("locking drops what was kept", store.derived.rows(.init()).isEmpty)

    var d = VaultData.starter()
    d.accounts = (1...3).map { Account(name: "Invented \($0)", kind: .current, openingCents: 100_000) }
    let shops = ["CONTINENTE", "PINGO DOCE", "LIDL", "SPOTIFY", "NETFLIX", "VODAFONE", "FNAC", "FARMACIA", "CINEMA", "LOJA INVENTADA"]
    let known = shops.map { d.category(for: "COMPRA \($0)") }
    d.transactions = (0..<20_000).map { i in
        Transaction(accountID: d.accounts[i % 3].id, date: Date.now.addingTimeInterval(Double(-i) * 6_000),
                    text: "COMPRA \(shops[i % 10]) \(i % 97)", cents: -(100 + i % 5_000), categoryID: known[i % 10])
    }
    func ms(_ work: () throws -> Void) rethrows -> Int {
        let start = Date.now
        try work()
        return Int(Date.now.timeIntervalSince(start) * 1000)
    }
    do {
        let key = SymmetricKey(size: .bits256)
        let saving = try ms { try v.save(d, key) }
        _ = try v.recover(with: Vault.text(for: key))
        var kept = Derived(VaultData())
        let open = try ms {
            var (data, k) = try v.open()
            _ = v.noteOpened(k)
            _ = data.upgrade()
            kept = Derived(data)
            _ = kept.netWorthCents
            for back in 0..<6 { _ = kept.month(Calendar.current.date(byAdding: .month, value: -back, to: .now)!) }
            _ = kept.charges()
        }
        let list = ms { _ = kept.rows(.init()) }
        let word = "CONTINENTE"
        let typing = (1...word.count).map { n in ms { _ = kept.rows(.init(search: String(word.prefix(n)))) } }.max() ?? 0
        print("measured  20 000 rows: open \(open) ms, first list \(list) ms, slowest search keystroke \(typing) ms, save \(saving) ms")
        check("20 000 rows open and can be searched", kept.rows(.init(search: word)).count == 2_000)
    } catch { check("20 000 rows: \(error.localizedDescription)", false) }
}
