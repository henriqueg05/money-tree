import Foundation
import MoneyCore

/// What the screens read from the data: worked out when first asked for, and kept until the next change.
final class Derived {
    private let data: VaultData
    init(_ data: VaultData) { self.data = data }

    struct Balance { var all = 0, booked = 0 }
    private lazy var balances: [UUID: Balance] = {
        var out: [UUID: Balance] = [:]
        for a in data.accounts { out[a.id] = Balance(all: a.openingCents, booked: a.openingCents) }
        for t in data.transactions {
            out[t.accountID]?.all += t.cents
            if !t.isPending { out[t.accountID]?.booked += t.cents }
        }
        return out
    }()
    func balance(_ id: UUID) -> Balance { balances[id] ?? Balance() }
    lazy var netWorthCents: Int = data.accounts.reduce(data.investedCents) { $0 + balance($1.id).all }

    lazy var accounts = Dictionary(data.accounts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    lazy var categories = Dictionary(data.categories.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    lazy var transactions = Dictionary(data.transactions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

    struct Totals { let income, spent: Int; let byCategory: [UUID?: Int] }
    private var months: [Date: Totals] = [:]
    func month(_ date: Date) -> Totals {
        let start = Calendar.current.dateInterval(of: .month, for: date)?.start ?? date
        if let kept = months[start] { return kept }
        let new = Totals(income: data.income(start), spent: data.spent(start), byCategory: data.spentByCategory(start))
        months[start] = new
        return new
    }

    /// Regular charges depend on the day as well as on the data.
    struct Charges { let day: Date; let list: [Subscription]; let left: Int }
    private var kept: Charges?
    func charges(now: Date = .now) -> Charges {
        let day = Calendar.current.startOfDay(for: now)
        if let kept, kept.day == day { return kept }
        let list = data.subscriptions(now: now)
        let new = Charges(day: day, list: list, left: data.afterNextCharges(now: now, charges: list))
        kept = new
        return new
    }

    /// Newest first, each with the label a search looks through.
    private lazy var newest: [(row: Transaction, label: String)] = data.transactions
        .sorted { $0.date > $1.date }.map { ($0, $0.text.folded + "\n" + $0.note.folded) }

    struct Query: Equatable { var account: UUID?; var onlyMissing = false, onlyPending = false; var search = "" }
    private var shown: (query: Query, rows: [Transaction])?
    /// `search` is already folded.
    func rows(_ q: Query) -> [Transaction] {
        if let shown, shown.query == q { return shown.rows }
        let rows = newest.compactMap { row, label -> Transaction? in
            guard q.account == nil || row.accountID == q.account,
                  !q.onlyMissing || (row.categoryID == nil && !row.isTransfer),
                  !q.onlyPending || row.isPending,
                  q.search.isEmpty || label.range(of: q.search, options: .literal) != nil else { return nil }
            return row
        }
        shown = (q, rows)
        return rows
    }
}
