import Foundation

// The review of a finished month. Figures are worked out from the rows each time, so that late
// imports are right. Only goals have no history: they are kept when a review is first shown.

private let reviewsSection = "reviews"

public struct ReviewGoal: Codable, Hashable {
    public var name: String
    public var savedCents: Int
    public var targetCents: Int
    public var reached: Bool { targetCents > 0 && savedCents >= targetCents }
    public init(name: String, savedCents: Int, targetCents: Int) {
        self.name = name; self.savedCents = savedCents; self.targetCents = targetCents
    }
}

/// What is kept of a review that has been shown.
public struct StoredReview: Codable, Hashable {
    public var goals: [ReviewGoal]
}

public struct CategoryChange: Hashable {
    /// Nil for rows without a label.
    public let category: UUID?
    public let cents: Int
    public let usualCents: Int
    public var change: Int { cents - usualCents }
}

public struct ReviewCharge: Hashable, Identifiable {
    public var id: String { key }
    public let key: String
    public let name: String
    public let cents: Int
    public let previousCents: Int
}

/// One date of a regular cost in the month, at my part.
public struct ReviewCost: Hashable {
    public enum State: Hashable { case paid, markedPaid, unpaid }
    public let name: String
    /// The day it was paid, or else the day it was due.
    public let date: Date
    public let cents: Int
    public let state: State
    /// Only the month it was due in is known.
    public let monthOnly: Bool
}

public struct MonthReview {
    public let income: Int
    /// Without `putByCents`.
    public let spent: Int
    public var kept: Int { income - spent }
    /// How many earlier months the usual month was worked out from. Below 2 there are no changes.
    public let usualMonths: Int
    /// False when the imports do not cover this month in full. Then there are no changes either.
    public let complete: Bool
    public let changes: [CategoryChange]
    public let newCharges: [ReviewCharge]
    public let priceRises: [ReviewCharge]
    public let goals: [ReviewGoal]
    public let costs: [ReviewCost]
    /// Paid this month out of money put by in earlier ones, and so not counted as spent.
    public let putByCents: Int
}

public extension VaultData {
    /// "2026-03". The keys of the stored reviews, and so which ones have been shown.
    static func reviewKey(_ month: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: month)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    /// Nil when the stored reviews cannot be read.
    var storedReviews: [String: StoredReview]? {
        do { return try sections.value([String: StoredReview].self, for: reviewsSection) ?? [:] }
        catch { return nil }
    }

    func monthReview(_ month: Date, now: Date = .now) -> MonthReview {
        let (income, out) = sides(month)
        let book = costBook(pending: true)
        let putBy = putBySpending(book)
        let spent = max(0, out - (putBy[monthStart(month)]?.values.reduce(0, +) ?? 0))
        let coverage = Coverage(self, calendar: .current)
        let complete = coverage.covers(month, now: now)
        let usual = usualSpending(before: month, now: now, coverage: coverage, putBy: putBy)
        let charges = reviewCharges(month)
        let kept = storedReviews?[Self.reviewKey(month)]?.goals
        return MonthReview(income: income, spent: spent, usualMonths: usual.months, complete: complete,
                           changes: usual.months < 2 || !complete ? [] : largestChanges(month, usual: usual.cents, putBy: putBy),
                           newCharges: charges.new, priceRises: charges.rises, goals: kept ?? reviewGoals,
                           costs: reviewCosts(month, book: book), putByCents: out - spent)
    }

    /// What payments took from money put by, per month and category.
    private func putBySpending(_ book: CostBook) -> [Date: [UUID?: Int]] {
        let covered = Dictionary(book.matches.filter { $0.coveredCents > 0 }.map { ($0.movementID, $0.coveredCents) }) { a, _ in a }
        guard !covered.isEmpty else { return [:] }
        var out: [Date: [UUID?: Int]] = [:]
        for t in transactions {
            if let cents = covered[t.id] { out[monthStart(t.date), default: [:]][t.categoryID, default: 0] += cents }
        }
        return out
    }

    private func spending(_ month: Date, putBy: [Date: [UUID?: Int]]) -> [UUID?: Int] {
        var out = spentByCategory(month)
        for (category, cents) in putBy[monthStart(month)] ?? [:] {
            out[category] = out[category].flatMap { $0 > cents ? $0 - cents : nil }
        }
        return out
    }

    /// The month's payments of regular costs, and the dates in it that no payment covers.
    private func reviewCosts(_ month: Date, book: CostBook) -> [ReviewCost] {
        guard !book.costs.isEmpty else { return [] }
        let start = monthStart(month), end = monthStart(month, moved: 1)
        let last = Calendar.current.date(byAdding: .day, value: -1, to: end)!
        let names = Dictionary(book.costs.map { ($0.id, $0.name) }) { a, _ in a }
        var out = book.matches.filter { $0.date >= start && $0.date < end }.map {
            ReviewCost(name: names[$0.costID] ?? "", date: $0.date, cents: $0.coveredCents + $0.spendingCents,
                       state: .paid, monthOnly: false)
        }
        // What was marked paid by hand is what stops being owed only because of that mark.
        let unmarked = book.costs.map { cost in
            var c = cost
            c.paidThrough = nil
            return c
        }
        let open = Set(book.due(from: start, to: last))
        out += CostBook(costs: unmarked, rows: transactions, links: costLinks, pending: true, now: end, calendar: .current)
            .due(from: start, to: last).map {
                ReviewCost(name: names[$0.costID] ?? "", date: $0.date, cents: $0.myCents,
                           state: open.contains($0) ? .unpaid : .markedPaid, monthOnly: $0.monthOnly)
            }
        return out.filter { $0.cents > 0 }.sorted { ($0.date, $0.name) < ($1.date, $1.name) }
    }

    /// The latest finished month, when it has rows, and every one already shown. Newest first.
    func reviewMonths(now: Date = .now) -> [Date] {
        var months: [String: Date] = [:]
        let last = monthStart(now, moved: -1)
        if !inMonth(last).isEmpty { months[Self.reviewKey(last)] = last }
        for key in (storedReviews ?? [:]).keys {
            let parts = key.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 2,
                  let start = Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: 1)) else { continue }
            months[key] = start
        }
        return months.sorted { $0.key > $1.key }.map(\.value)
    }

    /// The month whose review should be announced: in the first 7 days, last month, until it is shown.
    func reviewDue(now: Date = .now) -> Date? {
        guard Calendar.current.component(.day, from: now) <= 7, let stored = storedReviews else { return nil }
        let last = monthStart(now, moved: -1)
        return stored[Self.reviewKey(last)] == nil && !inMonth(last).isEmpty ? last : nil
    }

    /// Keeps the goals as they are now, the first time only. False when nothing changed,
    /// which includes stored reviews that cannot be read.
    @discardableResult
    mutating func recordReview(_ month: Date) -> Bool {
        let key = Self.reviewKey(month)
        guard var stored = storedReviews, stored[key] == nil else { return false }
        stored[key] = StoredReview(goals: reviewGoals)
        do { try sections.set(stored, for: reviewsSection) } catch { return false }
        return true
    }

    private var reviewGoals: [ReviewGoal] {
        goals.map { ReviewGoal(name: $0.name, savedCents: $0.savedCents, targetCents: $0.targetCents) }
    }

    private func monthStart(_ date: Date, moved: Int = 0) -> Date {
        let cal = Calendar.current
        let start = cal.dateInterval(of: .month, for: date)?.start ?? date
        return cal.date(byAdding: .month, value: moved, to: start) ?? start
    }

    /// Per category, the median of the complete months among the 6 earlier ones. A month without it counts as 0.
    private func usualSpending(before month: Date, now: Date, coverage: Coverage,
                               putBy: [Date: [UUID?: Int]]) -> (months: Int, cents: [UUID?: Int]) {
        let earlier = (1...6).map { monthStart(month, moved: -$0) }.filter { coverage.covers($0, now: now) }
        let spending = earlier.map { self.spending($0, putBy: putBy) }
        var usual: [UUID?: Int] = [:]
        for category in Set(spending.flatMap(\.keys)) {
            let values = spending.map { $0[category] ?? 0 }.sorted()
            let mid = values.count / 2
            usual[category] = values.count % 2 == 1 ? values[mid] : (values[mid - 1] + values[mid]) / 2
        }
        return (earlier.count, usual)
    }

    /// The three largest by size, more or less.
    private func largestChanges(_ month: Date, usual: [UUID?: Int], putBy: [Date: [UUID?: Int]]) -> [CategoryChange] {
        let now = spending(month, putBy: putBy)
        let names = Dictionary(categories.map { ($0.id, $0.name) }) { first, _ in first }
        func order(_ c: CategoryChange) -> (String, String) { (c.category.flatMap { names[$0] } ?? "", c.category?.uuidString ?? "") }
        let all = Set(now.keys).union(usual.keys).map { CategoryChange(category: $0, cents: now[$0] ?? 0, usualCents: usual[$0] ?? 0) }
        return Array(all.filter { $0.change != 0 }.sorted {
            abs($0.change) != abs($1.change) ? abs($0.change) > abs($1.change) : order($0) < order($1)
        }.prefix(3))
    }

    /// Regular charges that first show in this month, and those that cost more in it.
    private func reviewCharges(_ month: Date) -> (new: [ReviewCharge], rises: [ReviewCharge]) {
        let start = monthStart(month), end = monthStart(month, moved: 1)
        var copy = self
        copy.transactions = transactions.filter { $0.date < end }
        let atEnd = copy.subscriptions(now: end)
        copy.transactions = transactions.filter { $0.date < start }
        let before = Set(copy.allSubscriptions(now: start).map(\.key))
        let charged = Set(inMonth(month).filter { $0.cents < 0 && !$0.isPending }.map(\.text.merchantKey))
        let names = merchantNames
        // A merchant with a regular cost is shown with the costs.
        let covered = costKeys
        func charges(_ keep: (Subscription) -> Bool) -> [ReviewCharge] {
            atEnd.filter { ($0.labelled ? $0.last >= start : charged.contains($0.key)) && !covered.contains($0.key) && keep($0) }
                .map { ReviewCharge(key: $0.key, name: names[$0.key] ?? $0.name, cents: $0.cents, previousCents: $0.previousCents) }
                .sorted { ($0.name, $0.key) < ($1.name, $1.key) }
        }
        return (charges { !before.contains($0.key) }, charges(\.priceRise))
    }
}
