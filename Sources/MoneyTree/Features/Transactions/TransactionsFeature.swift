import MoneyCore
import SwiftUI

struct TransactionsFeature: Feature {
    let name = "Transactions", title = "Transactions", icon = "list.bullet.rectangle"
    let group = FeatureGroup.money
    let shortcut: KeyEquivalent? = "2"
    func view(go: @escaping (String) -> Void) -> AnyView { AnyView(TransactionsScreen()) }
    func checks(in dir: URL, _ check: (String, Bool) -> Void) { transactionsChecks(in: dir, check) }
    func addTransactionSheet() -> AnyView? { AnyView(TransactionForm(existing: nil)) }
    func badge(_ store: Store) -> Int { store.derived.needsDecision() }

    func snapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) {
        guard let row = store.data.transactions.filter({ $0.text == "SPOTIFY" }).max(by: { $0.date < $1.date }) else { return }
        // The window's width without the sidebar and its line.
        let usual = NSSize(width: 967, height: 780), narrow = NSSize(width: 767, height: 640)
        func screen(_ filters: TransactionFilters = TransactionFilters(), _ selection: Set<UUID> = []) -> AnyView {
            onPaper(TransactionsScreen(filters: filters, selection: selection), store)
        }
        for dark in [false, true] {
            let tail = dark ? " dark" : ""
            shot(screen(TransactionFilters(), [row.id]), "Transactions panel" + tail, usual, dark)
            shot(screen(TransactionFilters(), [row.id]), "Transactions panel narrow" + tail, narrow, dark)
            shot(screen(TransactionFilters(period: .lastThreeMonths, category: .missing, from: "5", to: "100")),
                 "Transactions filtered" + tail, narrow, dark)
            shot(screen(TransactionFilters(search: "nothing like this")), "Transactions nothing matches" + tail, narrow, dark)
        }
        // Two payments from three days ago and their returns today: one in full, one in part.
        let ago = Calendar.current.date(byAdding: .day, value: -3, to: .now) ?? .now
        let account = row.accountID
        store.change {
            $0.transactions += [
                Transaction(accountID: account, date: ago, text: "LOJA EXEMPLO", cents: -800),
                Transaction(accountID: account, date: .now, text: "LOJA EXEMPLO", cents: 800),
                Transaction(accountID: account, date: ago, text: "POSTO EXEMPLO", cents: -500),
                Transaction(accountID: account, date: .now, text: "DEVOLUCAO POSTO EXEMPLO", cents: 120),
            ]
        }
        for dark in [false, true] {
            shot(screen(), "Transactions returns" + (dark ? " dark" : ""), usual, dark)
        }
        store.openDemo()
    }
}
