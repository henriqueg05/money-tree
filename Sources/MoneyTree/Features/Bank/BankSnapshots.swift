import BankShared
import MoneyCore
import SwiftUI

/// The bank link in each of its states, with invented data.
@MainActor func bankSnapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) {
    func view(_ v: some View) -> AnyView { onPaper(v, store) }
    func both(_ name: String, _ size: NSSize, _ v: () -> AnyView) {
        shot(v(), name, size, false)
        shot(v(), name + " dark", size, true)
    }
    func info(_ key: String, _ name: String, _ tail: String) -> BankAccountInfo {
        BankAccountInfo(key: key, name: name, ibanTail: tail, updatesToday: 2)
    }
    func date(_ daysAgo: Int) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: Calendar.current.date(byAdding: .day, value: -daysAgo, to: .now)!)
    }
    let sheet = NSSize(width: 640, height: 560)

    store.openDemo()
    let mine = store.data.accounts[0], other = store.data.accounts[1]
    let rows = [BankRow(ref: "i1", date: date(9), text: "COMPRA LOJA INVENTADA", cents: -1_250, pending: false),
                BankRow(ref: "i2", date: date(4), text: "TRF EXEMPLO", cents: 4_000, pending: false),
                BankRow(ref: "i3", date: date(1), text: "PADARIA INVENTADA", cents: -320, pending: true)]
    let test = BankFetch(accounts: [
        BankAccountData(account: info("k1", "Conta Ordem", "123"), bookedCents: store.data.bookedBalance(mine), rows: rows, skipped: 1),
        BankAccountData(account: info("k2", "Conta Poupanca", "456"), bookedCents: 250_000, rows: Array(rows.prefix(2))),
        BankAccountData(account: info("k3", "Cartao", "789"),
                        failure: BankFailure(code: .badResponse, message: "Enable Banking answered with an error (HTTP 422).")),
    ], status: BankStatus(hasKey: true, connected: true))

    both("Bank 1 intro", sheet) { view(BankSheet(step: .intro)) }
    both("Bank 1 findings", NSSize(width: 640, height: 900)) { view(BankSheet(step: .intro, findings: true, height: 900)) }
    both("Bank 2 register", sheet) { view(BankSheet(step: .register)) }
    both("Bank 3 key", sheet) { view(BankSheet(step: .key)) }
    both("Bank 3 key stored", sheet) { view(BankSheet(step: .key, keyFile: URL(fileURLWithPath: "/invented/application.pem"))) }
    both("Bank 4 approve", sheet) { view(BankSheet(step: .approve)) }
    store.previewBank(test: test)
    both("Bank 5 accounts", NSSize(width: 640, height: 900)) {
        view(BankSheet(step: .accounts, choices: ["k1": .existing(mine.id), "k2": .new], height: 900))
    }

    // Linked: the consent is about to end, two payments need an answer, one pending row is gone, one balance differs.
    var gone: [UUID] = []
    store.change { d in
        gone = d.transactions.filter { $0.accountID == mine.id && $0.isPending }.suffix(1).map(\.id)
        let asked = d.transactions.filter { $0.accountID == mine.id && !$0.isPending }.sorted { $0.date > $1.date }.prefix(2)
        let questions = asked.map { t -> BankQuestion in
            var row = Transaction(accountID: mine.id, date: Calendar.current.date(byAdding: .day, value: 2, to: t.date)!,
                                  text: "PAGAMENTO " + t.text, cents: t.cents)
            row.fromBank = true
            return BankQuestion(existing: t.id, row: row)
        }
        d.bank = BankState(links: [BankLink(key: "k1", name: "Conta Ordem", accountID: mine.id, bankCents: d.bookedBalance(mine) - 1_250),
                                   BankLink(key: "k2", name: "Conta Poupanca", accountID: other.id, bankCents: d.bookedBalance(other)),
                                   BankLink(key: "k3", name: "Cartao")],
                           lastUpdate: .now.addingTimeInterval(-7_200),
                           consentEnds: Calendar.current.date(byAdding: .day, value: 4, to: .now), questions: questions)
    }
    store.previewBank(status: BankStatus(hasKey: true, connected: true, accounts: test.accounts.map(\.account)),
                      rows: ["k1": rows], gone: gone)
    both("Bank linked", NSSize(width: 1180, height: 1250)) { view(RootView(screen: "Accounts")) }
    both("Bank linked narrow", NSSize(width: 980, height: 640)) { view(RootView(screen: "Accounts")) }
    both("Bank banner", NSSize(width: 1180, height: 780)) { view(RootView(screen: "Overview")) }
    both("Bank check", sheet) {
        view(CheckSheet(statement: VaultData.bankStatement(rows: rows, bankCents: store.data.bookedBalance(mine) - 1_250)!,
                        account: mine.id, fromBank: true))
    }

    store.change { $0.disconnectBank() }
    store.previewBank(disconnected: false)
    both("Bank disconnected", NSSize(width: 1180, height: 780)) { view(RootView(screen: "Accounts")) }
}
