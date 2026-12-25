import Foundation

// The starting balance: worked out from today's balance, and kept right when older history arrives.

/// What an import did. Settled rows replaced pending ones, so they are not counted as added.
/// Replaced rows took the place of two, and held ones wait for an answer: neither counts as added.
public struct Merged {
    public var added = 0, settled = 0, replaced = 0, held = 0
    public init() {}
}

public extension VaultData {
    /// The starting balance that makes the account's booked balance equal `balanceNow`.
    /// The bank's balance today does not include pending rows.
    func openingCents(for account: UUID, balanceNow: Int) -> Int {
        transactions.reduce(balanceNow) { $1.accountID == account && !$1.isPending ? $0 - $1.cents : $0 }
    }

    /// Of the booked rows a merge would add to this account, how many are older history, and their sum: those dated
    /// before its earliest day, and, when there is at least one such row, those dated on that day too.
    func olderRows(in incoming: [Transaction], account: UUID) -> (count: Int, cents: Int) {
        older(among: plan(incoming).added, account: account)
    }

    /// Merges. With `keepingTodaysBalance`, the older rows are taken out of the starting balance,
    /// which already contained them. Newer rows always change the balance.
    /// A row that may replace two here is not added until `answers` says, by the id of the charge.
    /// One that may be a row already here waits for `same`, by the id of that row.
    @discardableResult
    mutating func merge(_ incoming: [Transaction], into account: UUID, keepingTodaysBalance: Bool,
                        answers: [UUID: ReplacementAnswer] = [:], same: [UUID: SameAnswer] = [:]) -> Merged {
        var p = plan(incoming)
        var done = Merged()
        var swaps: [Replacement] = [], joins: [SamePayment] = [], aside: Set<UUID> = []
        for s in samePayments(in: incoming, plan: p, account: account) {
            switch same[s.id] {
            case .two: continue
            case .same: joins.append(s)
            case nil: done.held += 1
            }
            aside.insert(s.row.id)
        }
        for r in replacements(in: incoming, plan: p, account: account) {
            switch answers[r.id] {
            case .keepAll: continue
            case .swap: swaps.append(r)
            case nil: done.held += 1
            }
            aside.insert(r.row.id)
        }
        p.added.removeAll { aside.contains($0.id) }
        let cents = older(among: p.added, account: account).cents // worked out before merging
        apply(p)
        for s in joins { if !join(s) { done.held += 1 } }
        for r in swaps { if replace(r) { done.replaced += 1 } else { done.held += 1 } }
        if keepingTodaysBalance, let i = accounts.firstIndex(where: { $0.id == account }) { accounts[i].openingCents -= cents }
        done.added = p.added.count; done.settled = p.settled.count
        return done
    }

    internal func older(among added: [Transaction], account: UUID) -> (count: Int, cents: Int) {
        // Calendar days. New rows of the earliest day alone are not older. A file that reaches further back
        // lists that whole day, so its new rows of that day were in the starting balance as well.
        // The starting balance knows nothing of pending rows, so the earliest booked row marks where history
        // begins. With nothing booked yet, the earliest pending one has to do.
        let mine = transactions.filter { $0.accountID == account }, booked = mine.filter { !$0.isPending }
        guard let first = (booked.isEmpty ? mine : booked).map(\.date).min()
            .map({ Calendar.current.startOfDay(for: $0) }) else { return (0, 0) }
        let new = added.filter { $0.accountID == account && !$0.isPending }
        guard new.contains(where: { $0.date < first }) else { return (0, 0) }
        let older = new.filter { Calendar.current.startOfDay(for: $0.date) <= first }
        return (older.count, older.reduce(0) { $0 + $1.cents })
    }
}
