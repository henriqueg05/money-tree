import BankShared
import Foundation

// Adding what the bank link fetched. Its descriptions can differ from those of a file, so text never
// decides: the bank's reference, then the amount and the day, and the owner when that is not enough.

/// Marks the key of a row that was only pending on a row already booked. Such a row can still be
/// matched by the booked version of the payment, which may carry another key.
private let pendingMark = "pending:"

/// A reference can come round again, so it only counts for rows this many days apart.
private let referenceDays = 10

private extension Transaction {
    var linkKey: String? { bankRef.map { $0.hasPrefix(pendingMark) ? String($0.dropFirst(pendingMark.count)) : $0 } }
    /// Not tied to a booked bank row.
    var isLoose: Bool { bankRef?.hasPrefix(pendingMark) ?? true }
}

private func days(_ a: Date, _ b: Date) -> Int {
    let c = Calendar.current
    return c.dateComponents([.day], from: c.startOfDay(for: a), to: c.startOfDay(for: b)).day ?? .max
}

public extension VaultData {
    /// Adds what is new in one account's bank rows, settles pending rows, and leaves the doubtful ones as
    /// questions. `gone` are pending rows from the bank that it no longer lists. They are not removed.
    @discardableResult
    mutating func mergeBank(_ rows: [BankRow], into account: UUID, keepingTodaysBalance: Bool)
        -> (added: Int, settled: Int, asked: Int, gone: [Transaction]) {
        guard accounts.contains(where: { $0.id == account }) else { return (0, 0, 0, []) }
        var incoming = bankRows(rows, account: account)

        // Questions of deleted accounts go. One whose row here was deleted, or has since been linked to
        // another bank row, gives its bank row back to be matched again.
        let known = Set(accounts.map(\.id))
        var questions: [BankQuestion] = []
        for q in bank?.questions ?? [] where known.contains(q.row.accountID) {
            let open = transactions.contains { $0.id == q.existing && $0.accountID == q.row.accountID && $0.isLoose }
            if q.row.accountID != account || open { questions.append(q) }
            else if !q.row.isPending, !incoming.contains(where: { $0.bankRef == q.row.bankRef && $0.cents == q.row.cents }) {
                incoming.append(q.row)
            }
        }
        incoming = incoming.enumerated().sorted { ($0.element.date, $0.offset) < ($1.element.date, $1.offset) }.map(\.element)

        let mine = transactions.indices.filter { transactions[$0].accountID == account }
        var taken: Set<Int> = [], done: Set<Int> = []
        var settled: [(index: Int, row: Transaction)] = []

        /// One to one. Among the rows that fit, the lowest rank, then the nearest date.
        func match(pending: Bool, _ fits: (Transaction, Transaction) -> Bool,
                   rank: (Transaction) -> Int = { _ in 0 }, then: (Int, Transaction) -> Void = { _, _ in }) {
            for (n, row) in incoming.enumerated() where row.isPending == pending && !done.contains(n) {
                let found = mine.filter { !taken.contains($0) && fits(transactions[$0], row) }.min {
                    let a = transactions[$0], b = transactions[$1]
                    return (rank(a), abs(days(a.date, row.date)), a.date, $0) < (rank(b), abs(days(b.date, row.date)), b.date, $1)
                }
                guard let i = found else { continue }
                taken.insert(i); done.insert(n)
                then(i, row)
            }
        }
        func sameKey(_ t: Transaction, _ row: Transaction) -> Bool {
            t.linkKey == row.bankRef && t.cents == row.cents && abs(days(t.date, row.date)) <= referenceDays
        }

        /// The day and cents of a row key.
        func dayAndCents(_ key: String) -> String { key.split(separator: "|").prefix(2).joined(separator: "|") + "|" }
        // Rows counted as what they used to be: one to one, apart from `taken`.
        var usedAsWas: Set<Int> = []
        /// A row matched as pending does not count again when it used to be on the same day for the same amount.
        func countAsWas(_ i: Int, _ row: Transaction) {
            let day = dayAndCents(row.sameRowKey), t = transactions[i]
            if dayAndCents(t.sameRowKey) == day && t.wasPending?.hasPrefix(day) == true { usedAsWas.insert(i) }
        }

        // 1. The key, for all rows before anything else is tried.
        match(pending: false, { !$0.isPending && sameKey($0, $1) }, then: { transactions[$0].bankRef = $1.bankRef })
        match(pending: false, { $0.isPending && sameKey($0, $1) }, then: { settled.append(($0, $1)) })
        match(pending: true, sameKey, rank: { $0.isPending ? 0 : 1 }, then: countAsWas)

        // Rows already waiting for an answer are not dealt with again.
        var waiting: [BankQuestion] = []
        for var q in questions {
            guard q.row.accountID == account else { waiting.append(q); continue }
            let n = incoming.indices.first { n in
                let row = incoming[n]
                guard !done.contains(n), row.cents == q.row.cents else { return false }
                if row.bankRef == q.row.bankRef && abs(days(q.row.date, row.date)) <= referenceDays { return true }
                return q.row.isPending && !row.isPending && (0...referenceDays).contains(days(q.row.date, row.date))
            }
            if let n {
                done.insert(n)
                if q.row.isPending && !incoming[n].isPending { q.row = incoming[n] }
                waiting.append(q)
            } else if !q.row.isPending {
                waiting.append(q) // older than what was fetched
            }
        }
        var asked = Set(waiting.map(\.existing)), newQuestions = 0
        func ask(pending: Bool, _ fits: (Transaction) -> Bool) {
            for (n, row) in incoming.enumerated() where row.isPending == pending && !done.contains(n) {
                let found = mine.filter {
                    let t = transactions[$0]
                    return !taken.contains($0) && !asked.contains(t.id) && fits(t) && t.isLoose
                        && t.cents == row.cents && abs(days(t.date, row.date)) <= 3
                }.min { abs(days(transactions[$0].date, row.date)) < abs(days(transactions[$1].date, row.date)) }
                guard let i = found else { continue }
                asked.insert(transactions[i].id); done.insert(n)
                waiting.append(BankQuestion(existing: transactions[i].id, row: row))
                newQuestions += 1
            }
        }

        // 2. The same amount on the same day.
        match(pending: false, { !$0.isPending && $0.cents == $1.cents && days($0.date, $1.date) == 0 },
              rank: { $0.isLoose ? 0 : 1 }, then: { transactions[$0].bankRef = $1.bankRef })

        // 3. The rules that settle pending rows, among those not matched yet.
        let left = incoming.indices.filter { !incoming[$0].isPending && !done.contains($0) }
        var rest = self
        let free = mine.filter { !taken.contains($0) }
        rest.transactions = free.map { transactions[$0] }
        for (n, i) in rest.settlements(left.map { incoming[$0] }) {
            taken.insert(free[i]); done.insert(left[n])
            settled.append((free[i], incoming[left[n]]))
        }

        // 4. Close, but not certain.
        ask(pending: false) { !$0.isPending }

        // A pending row is here already as any row, or as what a settled row used to be.
        match(pending: true, { $0.cents == $1.cents && days($0.date, $1.date) == 0 },
              rank: { $0.isLoose ? 0 : 1 }, then: { i, row in
            countAsWas(i, row)
            if transactions[i].isPending && transactions[i].bankRef == nil { transactions[i].bankRef = row.bankRef }
        })
        // What a settled row used to be counts even when a booked row has taken it.
        for (n, row) in incoming.enumerated() where row.isPending && !done.contains(n) {
            let day = dayAndCents(row.sameRowKey)
            guard let i = mine.first(where: {
                !usedAsWas.contains($0) && transactions[$0].wasPending?.hasPrefix(day) == true
            }) else { continue }
            usedAsWas.insert(i); taken.insert(i); done.insert(n)
        }
        ask(pending: true) { _ in true }

        // 5. Everything else is new.
        let matcher = Matcher(self)
        let added = incoming.indices.filter { !done.contains($0) }.map { labelled(incoming[$0], matcher) }
        settled = settled.sorted { $0.index < $1.index }.map { ($0.index, labelled($0.row, matcher)) }
        let gone = mine.filter { !taken.contains($0) && transactions[$0].isPending && transactions[$0].fromBank == true }
            .map { transactions[$0] }

        let older = olderCents(added, account: account) // worked out before adding
        apply(MergePlan(added: added, settled: settled))
        for (i, row) in settled { transactions[i].bankRef = row.bankRef }
        if keepingTodaysBalance, let a = accounts.firstIndex(where: { $0.id == account }) { accounts[a].openingCents -= older }

        if bank != nil || !waiting.isEmpty {
            var state = bank ?? BankState()
            state.questions = waiting
            bank = state
        }
        return (added.count, settled.count, newQuestions, gone)
    }

    /// The owner says whether a bank row is the one already here. If that one has since been deleted or
    /// linked to another bank row, the bank row is added either way. With `keepingTodaysBalance`, a row
    /// from before the account's history is taken out of the starting balance.
    mutating func answerBankQuestion(_ id: UUID, same: Bool, keepingTodaysBalance: Bool = true) {
        guard let q = bank?.questions.first(where: { $0.id == id }) else { return }
        bank?.questions.removeAll { $0.id == id }
        let account = q.row.accountID
        guard let a = accounts.firstIndex(where: { $0.id == account }) else { return }
        let row = labelled(q.row, Matcher(self))
        let i = transactions.firstIndex { $0.id == q.existing && $0.accountID == account && $0.isLoose }
        if same, let i {
            if transactions[i].isPending && !row.isPending {
                apply(MergePlan(settled: [(i, row)]))
                transactions[i].bankRef = row.bankRef
            } else {
                let onlyPending = row.isPending && !transactions[i].isPending
                transactions[i].bankRef = row.bankRef.map { onlyPending ? pendingMark + $0 : $0 }
            }
        } else {
            let older = olderCents([row], account: account)
            apply(MergePlan(added: [row]))
            if keepingTodaysBalance { accounts[a].openingCents -= older }
        }
    }

    /// Removes a pending row that came from the bank and is no longer there. Ask the owner first.
    mutating func removeGonePending(_ id: UUID) {
        transactions.removeAll { $0.id == id && $0.isPending && $0.fromBank == true }
    }

    /// The starting balance of a new account: the bank's booked balance less its booked rows.
    static func openingCents(rows: [BankRow], bankCents: Int) -> Int {
        rows.reduce(bankCents) { !$1.pending && Statement.date($1.date) != nil ? $0 - $1.cents : $0 }
    }

    /// The booked rows as a statement, oldest first, with a balance that ends at `bankCents`,
    /// so that `check` can show where the app differs. Nil when there is no booked row.
    static func bankStatement(rows: [BankRow], bankCents: Int) -> Statement? {
        let booked = rows.enumerated().filter { !$0.element.pending && Statement.date($0.element.date) != nil }
        guard !booked.isEmpty else { return nil }
        func ordered(reversed: Bool) -> [BankRow] {
            booked.sorted {
                let a = Statement.date($0.element.date)!, b = Statement.date($1.element.date)!
                return a != b ? a < b : (reversed ? $0.offset > $1.offset : $0.offset < $1.offset)
            }.map(\.element)
        }
        func addsUp(_ list: [BankRow]) -> Bool {
            list.last?.balanceAfterCents == bankCents && zip(list, list.dropFirst()).allSatisfy { a, b in
                a.balanceAfterCents.map { $0 + b.cents } == b.balanceAfterCents && b.balanceAfterCents != nil
            }
        }
        // The bank may list a day's rows either way round.
        let forward = ordered(reversed: false), backward = ordered(reversed: true)
        let given = addsUp(forward) ? forward : addsUp(backward) ? backward : nil
        var balance = openingCents(rows: rows, bankCents: bankCents)
        func amount(_ cents: Int) -> String {
            let n = cents.magnitude, c = n % 100
            return "\(cents < 0 ? "-" : "")\(n / 100),\(c < 10 ? "0" : "")\(c)"
        }
        var csv = "Data;Descricao;Valor;Saldo\n"
        for r in given ?? forward {
            balance += r.cents
            let text = bankText(r.text).replacingOccurrences(of: "\"", with: "\"\"")
            csv += "\(r.date);\"\(text)\";\(amount(r.cents));\(amount(given == nil ? balance : r.balanceAfterCents!))\n"
        }
        return Statement(Data(csv.utf8))
    }
}

/// The text as a file import would store it.
private func bankText(_ raw: String) -> String {
    let t = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ").hidingLongNumbers
    return t.isEmpty ? "No description" : t
}

private extension VaultData {
    /// The rows as transactions, carrying their key. The category is only what the merchant code suggests.
    func bankRows(_ rows: [BankRow], account: UUID) -> [Transaction] {
        rows.compactMap { r in
            guard let date = Statement.date(r.date) else { return nil }
            var t = Transaction(accountID: account, date: date, text: bankText(r.text), cents: r.cents, pending: r.pending)
            let ref = r.ref?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            t.bankRef = ref.isEmpty ? "\(r.date)|\(r.cents)|\(t.text.folded)" : ref
            t.fromBank = true
            t.categoryID = merchantCategory(r.mcc)
            return t
        }
    }

    func merchantCategory(_ mcc: String?) -> UUID? {
        guard let code = mcc.flatMap({ Int($0) }) else { return nil }
        let name: String
        switch code {
        case 7995, 7800...7802: name = "Casino"
        case 5411: name = "Groceries"
        case 5812...5814: name = "Eating out"
        case 5541, 5542: name = "Car and rides"
        case 4111, 4131: name = "Transport"
        case 5912, 8011...8099: name = "Health"
        case 8211...8299: name = "Education"
        case 6010, 6011: name = "Cash withdrawals"
        default: return nil
        }
        return categories.first { $0.name.folded == name.folded }?.id
    }

    /// A rule wins over the merchant code.
    func labelled(_ row: Transaction, _ matcher: Matcher) -> Transaction {
        var t = row
        t.categoryID = matcher.category(for: t.text) ?? t.categoryID.flatMap { id in categories.contains { $0.id == id } ? id : nil }
        return t
    }

    /// The sum of the rows that are older history, by the same rule as a file import.
    func olderCents(_ added: [Transaction], account: UUID) -> Int { older(among: added, account: account).cents }
}
