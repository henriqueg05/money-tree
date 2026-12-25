import Foundation

// Adding a statement: what is new, what settles a pending row and what is already here.

public extension Transaction {
    /// Date, amount and text: what makes two rows of one account the same.
    var sameRowKey: String {
        let d = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(d.year!)-\(d.month!)-\(d.day!)|\(cents)|\(text.folded)"
    }
    /// Pending for more than 14 days. The owner decides what happened; nothing is deleted.
    func isStale(now: Date = .now) -> Bool {
        let c = Calendar.current
        return isPending && (c.dateComponents([.day], from: c.startOfDay(for: date), to: c.startOfDay(for: now)).day ?? 0) > 14
    }
}

/// What a merge is going to do. Working it out changes nothing and labels nothing.
struct MergePlan {
    var added: [Transaction] = []
    /// A booked row from the statement, and the place of the pending row it replaces.
    var settled: [(index: Int, row: Transaction)] = []
}

public extension VaultData {
    /// Adds only what is new, and returns how many. Two identical coffees on one day are both kept,
    /// and importing the same statement twice adds nothing.
    @discardableResult
    mutating func merge(_ incoming: [Transaction]) -> Int {
        let p = plan(incoming)
        apply(p)
        return p.added.count
    }
}

extension VaultData {
    /// Which rows of a file are already here, and the places in `transactions` they use, none of them in
    /// `reserved`. The merge and every question about a file go by this.
    func alreadyHere(_ incoming: [Transaction], reserved: Set<Int> = []) -> (known: [Bool], used: Set<Int>) {
        // What one row here can stand for once: a day and an amount, however it is worded.
        // A row that replaced two stands for each of those as well.
        struct Slot: Hashable { let index: Int; let payment: Substring }
        func key(_ account: UUID, _ row: String) -> String { "\(account)|\(row)" }
        func slot(_ i: Int, _ row: String) -> Slot {
            Slot(index: i, payment: row[..<(row.range(of: "|", range: row.range(of: "|")!.upperBound..<row.endIndex)!.lowerBound)])
        }
        let extra = otherKeys, worded = sameKeys
        // A booked row is only already here as a booked one, or it could never settle its pending version.
        // A pending row is already here as any row, or as what a settled row used to be.
        var own: [String: [Slot]] = [:], other: [String: [Slot]] = [:]
        for (i, t) in transactions.enumerated() {
            own[key(t.accountID, t.sameRowKey), default: []].append(slot(i, t.sameRowKey))
            // A row saved from a badly read file is also known as what that text meant.
            let reread = StatementText.rereadings(t.text).map { text in
                var copy = t; copy.text = text; return copy.sameRowKey
            }
            for k in reread + (extra[t.id] ?? []) + (worded[t.id] ?? []) where k != t.sameRowKey {
                other[key(t.accountID, k), default: []].append(slot(i, k))
            }
        }
        var was: [String: [Slot]] = [:]
        for (i, t) in transactions.enumerated() {
            guard let k = t.wasPending, k != t.sameRowKey else { continue }
            was[key(t.accountID, k), default: []].append(Slot(index: i, payment: "was"))
        }
        var taken: Set<Slot> = [], known = Array(repeating: false, count: incoming.count)
        for pendingTurn in [false, true] { // the file's booked rows go first
            // A row's own key comes before what another row is only remembered by.
            for list in [own, other] + (pendingTurn ? [was] : []) {
                for (n, t) in incoming.enumerated() where t.isPending == pendingTurn && !known[n] {
                    guard let found = list[key(t.accountID, t.sameRowKey)]?.first(where: {
                        !taken.contains($0) && !reserved.contains($0.index) && (pendingTurn || !transactions[$0.index].isPending)
                    }) else { continue }
                    taken.insert(found); known[n] = true
                }
            }
        }
        return (known, Set(taken.map(\.index)))
    }

    func plan(_ incoming: [Transaction]) -> MergePlan {
        let known = alreadyHere(incoming).known
        let new = incoming.indices.filter { !known[$0] }.map { incoming[$0] }
        let match = settlements(new)
        return MergePlan(added: new.indices.filter { match[$0] == nil }.map { new[$0] },
                         settled: match.sorted { $0.key < $1.key }.map { ($0.value, new[$0.key]) })
    }

    /// Which new booked rows replace which pending rows, one to one: place in `new` to place in `transactions`.
    func settlements(_ new: [Transaction]) -> [Int: Int] {
        let c = Calendar.current
        func prepared(_ rows: [Transaction], _ places: [Int]) -> [(index: Int, row: Transaction, day: Date, merchant: String)] {
            places.sorted { (rows[$0].date, $0) < (rows[$1].date, $1) }
                .map { ($0, rows[$0], c.startOfDay(for: rows[$0].date), rows[$0].text.merchantKey) }
        }
        // Oldest first, so the older of two that fit equally is taken.
        let waiting = prepared(transactions, transactions.indices.filter { transactions[$0].isPending })
        guard !waiting.isEmpty else { return [:] }
        let booked = prepared(new, new.indices.filter { !new[$0].isPending })
        var match: [Int: Int] = [:], taken: Set<Int> = []
        // Same amount and merchant, then same amount, then same merchant and an amount within 20 percent.
        for pass in 1...3 {
            for b in booked where match[b.index] == nil {
                guard let found = waiting.first(where: { p in
                    guard !taken.contains(p.index), p.row.accountID == b.row.accountID, p.row.cents.signum() == b.row.cents.signum(),
                          (0...10).contains(c.dateComponents([.day], from: p.day, to: b.day).day ?? -1) else { return false }
                    let amount = p.row.cents == b.row.cents, merchant = p.merchant == b.merchant
                    switch pass {
                    case 1: return amount && merchant
                    case 2: return amount
                    default: return merchant && abs(b.row.cents - p.row.cents) * 100 <= abs(p.row.cents) * 20
                    }
                }) else { continue }
                match[b.index] = found.index; taken.insert(found.index)
            }
        }
        return match
    }

    mutating func apply(_ plan: MergePlan) {
        let matcher = Matcher(self)
        var fresh: Set<UUID> = []
        // In place: the row keeps its id, note, transfer mark and any category it has.
        for (i, booked) in plan.settled {
            var t = transactions[i]
            t.wasPending = t.sameRowKey
            t.date = booked.date; t.text = booked.text; t.cents = booked.cents; t.pending = nil
            t.categoryID = t.categoryID ?? booked.categoryID ?? matcher.category(for: booked.text)
            transactions[i] = t
            fresh.insert(t.id)
        }
        for var t in plan.added {
            if t.categoryID == nil { t.categoryID = matcher.category(for: t.text) }
            transactions.append(t)
            fresh.insert(t.id)
        }
        pairTransfers(fresh)
    }
}
