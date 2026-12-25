import Foundation

// Two exports may word one payment differently, or cut its description at another length. The owner says
// whether a row of the file and a row already here are one payment or two.

/// A row here and a row of the file with its account, amount and day, but other text.
public struct SamePayment: Identifiable, Equatable {
    public var id: UUID { here.id }
    public let here: Transaction
    public let row: Transaction
}

/// The owner's answer to a `SamePayment`.
public enum SameAnswer: Hashable, Sendable { case same, two }

extension String {
    /// Text without broken characters beats text with them, and then the fuller one wins.
    func isClearer(than other: String) -> Bool {
        if looksBroken != other.looksBroken { return other.looksBroken }
        return folded.count > other.folded.count
    }
}

extension VaultData {
    /// Pairs new booked rows of a file with rows here that the file does not otherwise account for,
    /// one to one and in the file's order. `plan` is `plan(incoming)`.
    func samePayments(in incoming: [Transaction], plan: MergePlan, account: UUID) -> [SamePayment] {
        let new = plan.added.filter { $0.accountID == account && !$0.isPending }
        guard !new.isEmpty else { return [] }
        let calendar = Calendar.current
        func key(_ t: Transaction) -> String { "\(calendar.startOfDay(for: t.date).timeIntervalSinceReferenceDate)|\(t.cents)" }
        let used = accounted(for: incoming, plan: plan)
        var free: [String: [Transaction]] = [:]
        for (i, t) in transactions.enumerated() where t.accountID == account && !used.contains(i) {
            free[key(t), default: []].append(t)
        }
        // Where several share a day and an amount: a cut description first, then the same merchant, then any.
        let fits: [(String, String) -> Bool] = [
            { $0.folded.hasPrefix($1.folded) || $1.folded.hasPrefix($0.folded) },
            { $0.merchantKey == $1.merchantKey },
            { _, _ in true },
        ]
        var match: [UUID: Transaction] = [:]
        for fit in fits {
            for row in new where match[row.id] == nil {
                let k = key(row)
                guard let n = free[k]?.firstIndex(where: { $0.text.folded != row.text.folded && fit($0.text, row.text) })
                else { continue }
                match[row.id] = free[k]!.remove(at: n)
            }
        }
        return new.compactMap { row in match[row.id].map { SamePayment(here: $0, row: row) } }
    }

    /// Makes the two one: the row here keeps its label and note, takes the clearer text and is known by
    /// both. False, and nothing changes, when the row is no longer as it was.
    mutating func join(_ s: SamePayment) -> Bool {
        guard let i = transactions.firstIndex(where: { $0.id == s.here.id }) else { return false }
        var t = transactions[i]
        guard t.accountID == s.row.accountID, t.cents == s.row.cents,
              Calendar.current.isDate(t.date, inSameDayAs: s.row.date) else { return false }
        let was = t.sameRowKey
        if s.row.text.isClearer(than: t.text) { t.text = s.row.text }
        guard rememberSame([was, s.row.sameRowKey].filter { $0 != t.sameRowKey }, for: t.id) else { return false }
        transactions[i] = t
        return true
    }
}

public extension VaultData {
    /// The rows of a file that may be rows already here under other text. Changes nothing.
    func samePayments(in incoming: [Transaction], account: UUID) -> [SamePayment] {
        samePayments(in: incoming, plan: plan(incoming), account: account)
    }
}
