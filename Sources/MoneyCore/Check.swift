import Foundation

// Checking the app against a statement. The bank's running balance shows where the two part.
// Looking changes nothing. Each change is a separate step that the owner asks for.

/// A place where the file's own balance does not follow from the row before.
public struct ChainBreak: Equatable, Identifiable {
    public var id: Int { line }
    public let line: Int
    public let expected: Int
    public let found: Int
    public var difference: Int { found - expected }
    public init(line: Int, expected: Int, found: Int) { self.line = line; self.expected = expected; self.found = found }
}

/// A new starting balance, with the one it replaces.
public struct StartCorrection: Equatable {
    public let account: UUID
    public let oldCents: Int
    public let newCents: Int
    public init(account: UUID, oldCents: Int, newCents: Int) {
        self.account = account; self.oldCents = oldCents; self.newCents = newCents
    }
}

public struct StatementCheck {
    /// A booked row of the file that the app does not have as booked.
    public struct Missing: Identifiable, Equatable {
        public var id: Int { row.line }
        public let row: Statement.Row
        /// The app has it, but only as pending. Adding it settles that row.
        public let pendingInApp: Bool
    }

    public let account: UUID
    /// The days of the first and last booked row of the file. Nil when it has none.
    public var first: Date?
    public var last: Date?
    public var newestFirst = false
    /// The app's booked balance and the statement's, before the first row and at the end of the last day.
    /// All nil when the file has no balance to compare with.
    public var appStartCents: Int?
    public var statementStartCents: Int?
    public var appEndCents: Int?
    public var statementEndCents: Int?

    public var missing: [Missing] = []
    /// Booked rows of the app, inside the file's days, that the file does not have.
    public var extra: [Transaction] = []
    /// Rows of the app on the first day from before the point where the file begins. Not a fault.
    public var earlierSameDay: [Transaction] = []
    /// Rows of the file's first day that the app has once, and may have to have twice.
    public var possibleSecond: [Statement.Row] = []
    /// Two rows of the app that the file does not have, and one of the file that may stand for both.
    public var replaced: [Replacement] = []
    public var unreadable: [Statement.Problem] = []
    public var breaks: [ChainBreak] = []
    /// Set when the difference was there before the first row, and it is safe to say by how much.
    public var startCorrection: StartCorrection?

    public var hasBalance: Bool { statementEndCents != nil }
    /// App less statement, at the end of the last day.
    public var endDiff: Int? { appEndCents.flatMap { a in statementEndCents.map { a - $0 } } }
    /// App less statement, before the first row. Anything but zero was wrong before this file begins.
    public var startDiff: Int? { appStartCents.flatMap { a in statementStartCents.map { a - $0 } } }
    /// Nothing to tell the owner. Without a balance column only the rows were compared.
    public var matches: Bool {
        first != nil && (endDiff ?? 0) == 0 && (startDiff ?? 0) == 0 && missing.isEmpty && extra.isEmpty
            && breaks.isEmpty && !unreadable.contains { $0.hasAmount }
    }
}

extension Statement {
    /// Follows the balance through rows given oldest first. A row without one just adds its amount.
    private static func walk(_ rows: [Row]) -> (start: Int?, end: Int?, matches: Int, breaks: [ChainBreak]) {
        var start: Int?, expected: Int?, before = 0, matches = 0, breaks: [ChainBreak] = []
        for r in rows {
            let cents = r.transaction.cents
            if let e = expected {
                let next = e + cents
                if let b = r.balance {
                    if b == next { matches += 1 } else { breaks.append(ChainBreak(line: r.line, expected: next, found: b)) }
                }
                expected = r.balance ?? next
            } else if let b = r.balance {
                start = b - before - cents
                expected = b
            } else {
                before += cents
            }
        }
        return (start, expected, matches, breaks)
    }

    /// Which way round the booked rows are, decided by the direction in which the balance adds up.
    /// Dates only settle a tie.
    static func chain(_ booked: [Row]) -> (newestFirst: Bool, start: Int?, end: Int?, breaks: [ChainBreak]) {
        let forward = walk(booked), backward = walk(booked.reversed())
        var newest = backward.matches > forward.matches
        if backward.matches == forward.matches, let a = booked.first, let b = booked.last {
            newest = a.transaction.date > b.transaction.date
        }
        let w = newest ? backward : forward
        return (newest, w.start, w.end, w.breaks)
    }
}

public extension VaultData {
    /// Compares one account with a statement, and changes nothing. Pending rows, in the file or the app,
    /// take no part.
    /// With `through`, app rows up to that day count too, so rows after the bank's last row show as extra.
    func check(_ statement: Statement, account: UUID, through: Date? = nil) -> StatementCheck {
        var out = StatementCheck(account: account)
        let parsed = statement.read(account: account)
        out.unreadable = parsed.problems
        let booked = parsed.rows.filter { !$0.transaction.isPending }
        let calendar = Calendar.current
        func day(_ t: Transaction) -> Date { calendar.startOfDay(for: t.date) }
        guard let from = booked.map({ day($0.transaction) }).min(),
              let lastFileDay = booked.map({ day($0.transaction) }).max() else { return out }
        let to = through.map { max(lastFileDay, calendar.startOfDay(for: $0)) } ?? lastFileDay
        out.first = from; out.last = to

        let mine = transactions.indices.filter { transactions[$0].accountID == account && !transactions[$0].isPending }
        let inside = mine.filter { (from...to).contains(day(transactions[$0])) }

        // One to one. Among equals the row with the owner's note or category is matched, so the bare one is extra.
        func worth(_ i: Int) -> Int { (transactions[i].note.isEmpty ? 0 : 2) + (transactions[i].categoryID == nil ? 0 : 1) }
        let ranked = inside.sorted { (-worth($0), $0) < (-worth($1), $1) }
        var free = Set(inside), matched = Array(repeating: false, count: booked.count)
        var partner: [Int: Int] = [:] // place in `booked` to place in `transactions`
        func pair(by key: (Transaction) -> String) {
            var pool: [String: [Int]] = [:]
            for i in ranked where free.contains(i) { pool[key(transactions[i]), default: []].append(i) }
            for (n, row) in booked.enumerated() where !matched[n] {
                let k = key(row.transaction)
                guard let i = pool[k]?.first else { continue }
                pool[k]?.removeFirst()
                free.remove(i)
                matched[n] = true
                partner[n] = i
            }
        }
        pair { $0.sameRowKey }
        // Rows that another row has since replaced. That row is not extra.
        let extraKeys = otherKeys, ownMatched = Set(partner.values)
        var remembered: [String: [Int]] = [:], standIns: [Int: Date] = [:]
        for i in mine { for k in extraKeys[transactions[i].id] ?? [] { remembered[k, default: []].append(i) } }
        for (n, row) in booked.enumerated() where !matched[n] {
            let k = row.transaction.sameRowKey
            guard let i = remembered[k]?.first else { continue }
            remembered[k]?.removeFirst()
            matched[n] = true
            standIns[i] = max(standIns[i] ?? .distantPast, day(row.transaction))
        }
        pair { "\(day($0).timeIntervalSinceReferenceDate)|\($0.cents)" }
        free.subtract(standIns.keys)
        // Its amount belongs on the day of the rows it replaced, unless the file also lists it itself.
        func balanceDay(_ i: Int) -> Date { (ownMatched.contains(i) ? nil : standIns[i]) ?? day(transactions[i]) }

        let absent = booked.indices.filter { !matched[$0] }.map { booked[$0] }
        let waiting = settlements(absent.map(\.transaction))
        out.missing = absent.enumerated().map { StatementCheck.Missing(row: $1, pendingInApp: waiting[$0] != nil) }

        let chain = Statement.chain(booked)
        out.newestFirst = chain.newestFirst
        out.breaks = chain.breaks
        if let start = chain.start, let end = chain.end, let a = accounts.first(where: { $0.id == account }) {
            var before = mine.filter { balanceDay($0) < from }.reduce(a.openingCents) { $0 + transactions[$1].cents }
            out.appEndCents = mine.filter { balanceDay($0) <= to }.reduce(a.openingCents) { $0 + transactions[$1].cents }
            // A file may begin partway through its first day. If the app's other rows of that day are exactly
            // what lies between, they came before it.
            let early = free.filter { day(transactions[$0]) == from }.sorted()
            let earlyCents = early.reduce(0) { $0 + transactions[$1].cents }
            if before != start, !early.isEmpty, before + earlyCents == start {
                out.earlierSameDay = early.map { transactions[$0] }
                free.subtract(early)
                before = start
            }
            out.appStartCents = before
            out.statementStartCents = start
            out.statementEndCents = end

            let difference = before - start
            if difference != 0 {
                out.possibleSecond = booked.indices
                    .filter { matched[$0] && day(booked[$0].transaction) == from && booked[$0].transaction.cents == -difference }
                    .map { booked[$0] }
                // A movement that could not be read just before the first row would look like a wrong start.
                let firstLine = (chain.newestFirst ? booked.last : booked.first)!.line
                let hidden = parsed.problems.contains {
                    !$0.stillRead && $0.hasAmount && (chain.newestFirst ? $0.line > firstLine : $0.line < firstLine)
                }
                if !hidden {
                    out.startCorrection = StartCorrection(account: account, oldCents: a.openingCents,
                                                          newCents: a.openingCents - difference)
                }
            }
        }
        out.extra = free.sorted().map { transactions[$0] }

        // Rows the file has, however it has them, and those of the first day from before it begins.
        var used = Set(partner.values).union(standIns.keys)
        used.formUnion(out.earlierSameDay.compactMap { t in transactions.firstIndex { $0.id == t.id } })
        if transactions.contains(where: { $0.accountID == account && $0.isPending }) {
            let all = parsed.rows.map(\.transaction)
            used.formUnion(accounted(for: all, plan: plan(all)).filter { transactions[$0].isPending })
        }
        // The one row may be missing here, or here already.
        let ones = booked.indices.compactMap { n -> Transaction? in
            if !matched[n] { return booked[n].transaction }
            return partner[n].map { transactions[$0] }.flatMap { $0.isTransfer ? nil : $0 }
        }
        out.replaced = replacements(of: ones, used: used, from: from, to: lastFileDay)
        return out
    }

    /// Adds one row the check found missing, even when an equal row is already here. It still settles a
    /// matching pending row, gets a category from the rules and is paired with a transfer.
    /// Check again afterwards: the findings describe the data as it was.
    mutating func addMissing(_ row: Statement.Row) {
        var t = row.transaction
        guard !t.isPending, accounts.contains(where: { $0.id == t.accountID }),
              !transactions.contains(where: { $0.id == t.id }) else { return }
        t.pending = nil
        if let i = settlements([t])[0] { apply(MergePlan(settled: [(i, t)])) }
        else { apply(MergePlan(added: [t])) }
    }

    /// Removes one row that the statement does not have. Ask the owner first.
    mutating func deleteExtra(_ id: UUID) {
        guard let i = transactions.firstIndex(where: { $0.id == id }) else { return }
        let gone = transactions.remove(at: i)
        // If it was one half of a transfer, an equal row that was left unpaired takes its place.
        guard gone.isTransfer,
              let j = transactions.firstIndex(where: {
                  $0.accountID == gone.accountID && $0.cents == gone.cents && !$0.isTransfer && !$0.isPending
                      && abs($0.date.timeIntervalSince(gone.date)) <= 3 * 86_400
              }) else { return }
        transactions[j].isTransfer = true
    }

    /// Does nothing if the starting balance has changed since the check.
    mutating func correctStart(_ c: StartCorrection) {
        guard let i = accounts.firstIndex(where: { $0.id == c.account }), accounts[i].openingCents == c.oldCents else { return }
        accounts[i].openingCents = c.newCents
    }
}
