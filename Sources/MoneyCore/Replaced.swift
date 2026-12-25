import Foundation

// A vending machine or a fuel pump takes a fixed amount and gives part of it back. An early statement
// shows both rows, a later one may show only the final amount. The owner says whether that is so.
// Also here: the other row keys a row is known by, so that a statement with the old rows adds nothing.

/// Two rows here, and one that may stand for both.
public struct Replacement: Identifiable, Equatable {
    public var id: UUID { charge.id }
    public let charge: Transaction
    public let refund: Transaction
    /// Their sum: a row of the file that is not here yet, or a row already here.
    public let row: Transaction
}

/// The owner's answer to a `Replacement`.
public enum ReplacementAnswer: Hashable, Sendable { case swap, keepAll }

public extension String {
    /// `merchantKey` without the words that mark a return, so that it equals that of the payment.
    var refundlessMerchantKey: String {
        let refund: Set<Substring> = ["DEVOLUCAO", "ESTORNO", "DEV", "REEMBOLSO", "ANULACAO", "CREDITO"]
        let words = folded.split { !($0.isLetter || $0 == ".") }.compactMap { word -> String? in
            let parts = word.split(separator: ".")
            guard parts.contains(where: refund.contains) else { return String(word) }
            let rest = parts.filter { !refund.contains($0) }
            return rest.isEmpty ? nil : rest.joined(separator: ".")
        }
        return words.isEmpty ? merchantKey : words.joined(separator: " ").merchantKey
    }
}

/// What the "import" section holds.
private struct ImportMemory: Codable {
    /// Row keys by transaction id.
    var alsoKnownAs: [String: [String]]?
    /// Other wordings of a row's own payment. Apart from the above, as the statement check must not
    /// take them for rows that were replaced.
    var sameAs: [String: [String]]?
}

private let memorySection = "import"

extension VaultData {
    /// The `sameRowKey`s a row is also known by, besides its own. Look them up by the id of a row that
    /// is here: what is kept for a deleted one then counts for nothing.
    var otherKeys: [UUID: [String]] { kept(\.alsoKnownAs) }
    /// The keys of a row's other wordings.
    var sameKeys: [UUID: [String]] { kept(\.sameAs) }

    private func kept(_ list: KeyPath<ImportMemory, [String: [String]]?>) -> [UUID: [String]] {
        guard let kept = (try? sections.value(ImportMemory.self, for: memorySection))?[keyPath: list] else { return [:] }
        var out: [UUID: [String]] = [:]
        for (id, keys) in kept { if let id = UUID(uuidString: id) { out[id] = keys } }
        return out
    }

    /// False, and nothing changes, when the section is one this version cannot read.
    mutating func remember(_ keys: [String], for id: UUID) -> Bool { keep(keys, for: id, in: \.alsoKnownAs) }
    mutating func rememberSame(_ keys: [String], for id: UUID) -> Bool { keep(keys, for: id, in: \.sameAs) }

    private mutating func keep(_ keys: [String], for id: UUID,
                               in list: WritableKeyPath<ImportMemory, [String: [String]]?>) -> Bool {
        do {
            var memory = try sections.value(ImportMemory.self, for: memorySection) ?? ImportMemory()
            var all = memory[keyPath: list] ?? [:]
            all[id.uuidString, default: []] += keys
            memory[keyPath: list] = all
            try sections.set(memory, for: memorySection)
            return true
        } catch {
            return false
        }
    }

    /// The places in `transactions` that rows of a file stand for, one to one: by the same row key,
    /// by what a settled row used to be, or by settling it. `plan` is `plan(incoming)`.
    func accounted(for incoming: [Transaction], plan: MergePlan) -> Set<Int> {
        let settled = Set(plan.settled.map(\.index))
        return settled.union(alreadyHere(incoming, reserved: settled).used)
    }

    /// For each of `ones`, two rows here that it may stand for. The two are not in `used`, are dated from
    /// `first` to `last`, and all three are of one merchant and within 5 days. No row is offered twice.
    func replacements(of ones: [Transaction], used: Set<Int>, from first: Date, to last: Date) -> [Replacement] {
        let calendar = Calendar.current
        func day(_ t: Transaction) -> Date { calendar.startOfDay(for: t.date) }
        let from = calendar.startOfDay(for: first), to = calendar.startOfDay(for: last)
        let free = transactions.indices.filter {
            !used.contains($0) && !transactions[$0].isTransfer && (from...to).contains(day(transactions[$0]))
        }
        guard free.contains(where: { transactions[$0].cents > 0 }) else { return [] }
        var groups: [String: [Transaction]] = [:]
        for i in free {
            let t = transactions[i]
            groups["\(t.accountID)|\(t.text.refundlessMerchantKey)", default: []].append(t)
        }
        var taken: Set<UUID> = [], out: [Replacement] = []
        for one in ones.sorted(by: { $0.date < $1.date }) where one.cents < 0 {
            let group = (groups["\(one.accountID)|\(one.text.refundlessMerchantKey)"] ?? [])
                .filter { !taken.contains($0.id) && $0.id != one.id && (!one.isPending || $0.isPending) }
            var best: (span: Int, charge: Transaction, refund: Transaction)?
            for charge in group where charge.cents < 0 {
                for refund in group where refund.cents > 0 && charge.cents + refund.cents == one.cents {
                    let days = [day(one), day(charge), day(refund)]
                    let span = calendar.dateComponents([.day], from: days.min()!, to: days.max()!).day ?? .max
                    guard span <= 5 else { continue }
                    if let b = best, (b.span, b.charge.date) <= (span, charge.date) { continue }
                    best = (span, charge, refund)
                }
            }
            guard let best else { continue }
            taken.formUnion([best.charge.id, best.refund.id])
            out.append(Replacement(charge: best.charge, refund: best.refund, row: one))
        }
        return out
    }
}

public extension VaultData {
    /// The rows of a file that may replace two rows the file does not have. Changes nothing.
    func replacements(in incoming: [Transaction], account: UUID) -> [Replacement] {
        replacements(in: incoming, plan: plan(incoming), account: account)
    }

    internal func replacements(in incoming: [Transaction], plan: MergePlan, account: UUID) -> [Replacement] {
        let days = incoming.filter { $0.accountID == account }.map(\.date)
        guard let first = days.min(), let last = days.max() else { return [] }
        // A pair of `samePayments` is asked about there, and only there.
        let pairs = samePayments(in: incoming, plan: plan, account: account)
        let paired = Set(pairs.flatMap { [$0.here.id, $0.row.id] })
        var used = accounted(for: incoming, plan: plan)
        used.formUnion(transactions.indices.filter { paired.contains(transactions[$0].id) })
        return replacements(of: plan.added.filter { $0.accountID == account && !paired.contains($0.id) },
                            used: used, from: first, to: last)
    }

    /// Puts the one row in the place of the two, with the charge's category and all notes. The balance
    /// stays. A row not here yet takes the charge's place; one already here stays and the two go.
    /// Returns false, and changes nothing, when the rows are no longer as they were.
    @discardableResult
    mutating func replace(_ r: Replacement) -> Bool {
        guard let c = transactions.firstIndex(where: { $0.id == r.charge.id }),
              let f = transactions.firstIndex(where: { $0.id == r.refund.id }) else { return false }
        let charge = transactions[c], refund = transactions[f]
        guard charge.accountID == r.row.accountID, refund.accountID == r.row.accountID,
              charge.cents + refund.cents == r.row.cents else { return false }
        let here = transactions.first { $0.id == r.row.id }
        var one = here ?? charge
        if here == nil {
            one.date = r.row.date; one.text = r.row.text; one.cents = r.row.cents
            one.pending = r.row.pending; one.wasPending = nil
        }
        one.categoryID = charge.categoryID ?? here?.categoryID ?? r.row.categoryID ?? category(for: one.text)
        var notes: [String] = []
        for note in [charge.note, refund.note, here?.note ?? r.row.note] where !note.isEmpty && !notes.contains(note) {
            notes.append(note)
        }
        one.note = notes.joined(separator: "; ")

        // Everything the two were known by. What is kept under the surviving id stays there.
        let extra = otherKeys, worded = sameKeys
        var keys: [String] = []
        for t in [charge, refund] {
            // The survivor's amount may change, so its other wordings are kept here too.
            keys += worded[t.id] ?? []
            keys.append(t.sameRowKey)
            if let was = t.wasPending, was != t.sameRowKey { keys.append(was) }
            if t.id != one.id { keys += extra[t.id] ?? [] }
        }
        guard remember(keys, for: one.id) else { return false }
        transactions.removeAll { ($0.id == charge.id || $0.id == refund.id) && $0.id != one.id }
        if let i = transactions.firstIndex(where: { $0.id == one.id }) { transactions[i] = one }
        return true
    }
}
