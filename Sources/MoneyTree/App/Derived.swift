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
    lazy var returns = data.partialReturns()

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

    /// Waiting too long depends on the day as well as on the data.
    private var decisions: (day: Date, count: Int)?
    /// Rows without a label, and pending rows that have waited too long. A row that is both counts once.
    func needsDecision(now: Date = .now) -> Int {
        let day = Calendar.current.startOfDay(for: now)
        if let decisions, decisions.day == day { return decisions.count }
        let count = data.transactions.count { ($0.categoryID == nil && !$0.isTransfer) || $0.isStale(now: now) }
        decisions = (day, count)
        return count
    }

    /// Merchants with rows that have no label.
    lazy var waitingMerchants = data.waitingMerchantCount()

    /// What needs the owner depends on the day too.
    private var needs: (day: Date, list: [Need])?
    func needsYou(now: Date = .now) -> [Need] {
        let day = Calendar.current.startOfDay(for: now)
        if let needs, needs.day == day { return needs.list }
        let list = data.needsYou(now: now)
        needs = (day, list)
        return list
    }

    private var costAsked: (day: Date, list: [CostQuestion])?
    func costQuestions(now: Date = .now) -> [CostQuestion] {
        let day = Calendar.current.startOfDay(for: now)
        if let costAsked, costAsked.day == day { return costAsked.list }
        let list = data.costQuestions(now: now)
        costAsked = (day, list)
        return list
    }

    private var late: (day: Date, list: [LateCharge])?
    func lateCharges(now: Date = .now) -> [LateCharge] {
        let day = Calendar.current.startOfDay(for: now)
        if let late, late.day == day { return late.list }
        let list = data.lateCharges(now: now)
        late = (day, list)
        return list
    }

    /// By the number of months asked for, nil for all.
    private var histories: [Int?: (day: Date, points: [WorthPoint])] = [:]
    func netWorthHistory(months: Int?, now: Date = .now) -> [WorthPoint] {
        let day = Calendar.current.startOfDay(for: now)
        if let kept = histories[months], kept.day == day { return kept.points }
        let points = data.netWorthHistory(months: months, now: now)
        histories[months] = (day, points)
        return points
    }

    /// What the investments come to. Depends on the day too. Each call on the data reads the stored
    /// section again, so everything a screen asks for is kept here.
    struct Investing {
        let day: CalendarDay
        let book: InvestmentBook
        let records: [UUID: HoldingRecord]
        let summary: InvestmentSummary
        let compareCents: Int?
    }
    private var invested: Investing?
    func investing(now: Date = .now) -> Investing {
        let day = CalendarDay(now)
        if let invested, invested.day == day { return invested }
        let new = Investing(day: day, book: data.investments,
                            records: Dictionary(data.holdings.map { ($0.id, data.holdingRecord($0)) }, uniquingKeysWith: { a, _ in a }),
                            summary: data.investmentSummary(now: now), compareCents: data.comparisonCents(now: now))
        invested = new
        return new
    }
    private var investedHistories: [InvestmentRange: (day: CalendarDay, points: [InvestmentPoint])] = [:]
    func investmentHistory(_ range: InvestmentRange, now: Date = .now) -> [InvestmentPoint] {
        let day = CalendarDay(now)
        if let kept = investedHistories[range], kept.day == day { return kept.points }
        let points = data.investmentHistory(range, now: now)
        investedHistories[range] = (day, points)
        return points
    }

    private lazy var names = data.merchantNames
    private var shownNames: [String: String] = [:]
    /// Kept per text, as a list asks for the same ones again and again.
    func name(_ text: String) -> String {
        if let kept = shownNames[text] { return kept }
        let new = (names.isEmpty ? nil : names[text.merchantKey]) ?? text.cleanName
        shownNames[text] = new
        return new
    }
    /// The owner's own name, for the search. A clean name is made of the bank's words, which are searched already.
    private func renamed(_ text: String) -> String {
        guard !names.isEmpty, let name = names[text.merchantKey] else { return "" }
        return "\n" + name.folded
    }

    /// Newest first, each with the label a search looks through.
    private lazy var newest: [(row: Transaction, label: String)] = data.transactions
        .sorted { $0.date > $1.date }.map { ($0, $0.text.folded + "\n" + $0.note.folded + self.renamed($0.text)) }

    /// A transfer counts as having no category at all: it matches neither `missing` nor `one`.
    enum CategoryPick: Hashable { case any, missing, one(UUID) }

    struct Query: Equatable {
        var account: UUID?
        var category = CategoryPick.any
        var onlyPending = false
        /// Already folded.
        var search = ""
        var dates: Range<Date>?
        /// Limits on the amount without its sign.
        var atLeast: Int?, atMost: Int?
    }

    /// One day of the rows shown, with the signed sum of those rows.
    struct Day: Identifiable {
        /// The start of the day.
        let id: Date
        let rows: [Transaction]
        let cents: Int
    }

    /// What one query shows.
    final class Shown {
        /// Changes whenever the rows are worked out again.
        let stamp = UUID()
        let rows: [Transaction]
        let days: [Day]
        let cents: Int
        lazy var ids = Set(rows.map(\.id))
        init(_ rows: [Transaction]) {
            self.rows = rows
            (days, cents) = Derived.days(rows)
        }
    }

    /// Splits rows that are newest first into days, and adds them up.
    static func days(_ rows: [Transaction]) -> (days: [Day], cents: Int) {
        let calendar = Calendar.current
        var days: [Day] = [], total = 0, first = 0, sum = 0
        var start = Date.distantPast
        for (i, row) in rows.enumerated() {
            if i == 0 || row.date < start {
                if i > 0 { days.append(Day(id: start, rows: Array(rows[first..<i]), cents: sum)) }
                start = calendar.startOfDay(for: row.date)
                first = i
                sum = 0
            }
            sum += row.cents
            total += row.cents
        }
        if !rows.isEmpty { days.append(Day(id: start, rows: Array(rows[first...]), cents: sum)) }
        return (days, total)
    }

    private var last: (query: Query, shown: Shown)?
    func shown(_ q: Query) -> Shown {
        if let last, last.query == q { return last.shown }
        let new = Shown(newest.compactMap { (row: Transaction, label: String) -> Transaction? in
            guard q.account == nil || row.accountID == q.account,
                  !q.onlyPending || row.isPending,
                  q.dates?.contains(row.date) ?? true,
                  q.atLeast.map({ abs(row.cents) >= $0 }) ?? true,
                  q.atMost.map({ abs(row.cents) <= $0 }) ?? true else { return nil }
            switch q.category {
            case .any: break
            case .missing: guard row.categoryID == nil, !row.isTransfer else { return nil }
            case .one(let id): guard row.categoryID == id, !row.isTransfer else { return nil }
            }
            guard q.search.isEmpty || label.range(of: q.search, options: .literal) != nil else { return nil }
            return row
        })
        last = (q, new)
        return new
    }
    func rows(_ q: Query) -> [Transaction] { shown(q).rows }

    /// Every merchant's rows, newest first. Built when first asked for.
    private lazy var merchants: [String: [Transaction]] = {
        var keys: [String: String] = [:], out: [String: [Transaction]] = [:]
        for (row, _) in newest {
            let key = keys[row.text] ?? row.text.merchantKey
            keys[row.text] = key
            out[key, default: []].append(row)
        }
        return out
    }()
    /// The other rows of this row's merchant, newest first.
    func others(like row: Transaction) -> [Transaction] {
        (merchants[row.text.merchantKey] ?? []).filter { $0.id != row.id }
    }
}
