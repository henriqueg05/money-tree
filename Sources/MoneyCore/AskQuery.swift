import Foundation

// A question about the money, as a small query: what to measure, of which label or merchant, when, and
// against what. Code reads it, runs it and does every sum. Nothing here changes the data.

public struct AskQuery: Equatable, Sendable {
    public enum Measure: String, Equatable, Sendable, CaseIterable { case spent, received, count }

    public enum Target: Equatable, Sendable {
        case all
        case label(UUID)
        /// A merchant's key.
        case merchant(String)
    }

    public enum Period: Equatable, Sendable {
        case month(year: Int, month: Int)
        case year(Int)
        case allTime

        static let names = ["January", "February", "March", "April", "May", "June", "July", "August", "September",
                            "October", "November", "December"]

        static func month(of date: Date, _ calendar: Calendar) -> Period {
            .month(year: calendar.component(.year, from: date), month: calendar.component(.month, from: date))
        }

        /// The most recent month of that name that is not in the future.
        static func latest(month: Int, now: Date, _ calendar: Calendar) -> Period {
            let year = calendar.component(.year, from: now)
            return .month(year: month <= calendar.component(.month, from: now) ? year : year - 1, month: month)
        }

        public var title: String {
            switch self {
            case .month(let year, let month): "\(Self.names[min(max(month, 1), 12) - 1]) \(year)"
            case .year(let year): "\(year)"
            case .allTime: "all time"
            }
        }

        /// Nil for all time.
        public func interval(_ calendar: Calendar) -> DateInterval? {
            var parts = DateComponents()
            switch self {
            case .month(let year, let month):
                parts.year = year; parts.month = month; parts.day = 1
                return calendar.date(from: parts).flatMap { calendar.dateInterval(of: .month, for: $0) }
            case .year(let year):
                parts.year = year; parts.month = 6; parts.day = 1
                return calendar.date(from: parts).flatMap { calendar.dateInterval(of: .year, for: $0) }
            case .allTime:
                return nil
            }
        }

        /// The period to compare with, or nil when there is none.
        public func shifted(_ comparison: Comparison) -> Period? {
            switch (self, comparison) {
            case (_, .nothing), (.allTime, _): nil
            case (.month(let year, let month), .previous):
                month == 1 ? .month(year: year - 1, month: 12) : .month(year: year, month: month - 1)
            case (.month(let year, let month), .yearEarlier): .month(year: year - 1, month: month)
            case (.year(let year), _): .year(year - 1)
            }
        }
    }

    public enum Comparison: String, Equatable, Sendable { case nothing, previous, yearEarlier }

    public var measure: Measure
    public var target: Target
    public var period: Period
    public var comparison: Comparison

    public init(_ measure: Measure, _ target: Target, _ period: Period, _ comparison: Comparison = .nothing) {
        self.measure = measure; self.target = target; self.period = period; self.comparison = comparison
    }
}

/// What a query gives: the figure and the rows that make it up.
public struct AskAnswer: Equatable {
    public let query: AskQuery
    /// Cents, or a number of payments for a count.
    public let value: Int
    /// Newest first.
    public let rows: [Transaction]
    /// The period compared with and its figure.
    public let other: (period: AskQuery.Period, value: Int)?

    public static func == (a: AskAnswer, b: AskAnswer) -> Bool {
        a.query == b.query && a.value == b.value && a.rows == b.rows
            && a.other?.period == b.other?.period && a.other?.value == b.other?.value
    }
}

public struct AskMerchant: Equatable, Sendable {
    public let key: String
    /// The name shown.
    public let name: String
    public init(key: String, name: String) { self.key = key; self.name = name }
}

public extension VaultData {
    /// Every merchant with a row that is not a transfer, by name.
    func askMerchants() -> [AskMerchant] {
        let names = merchantNames
        var found: [String: (date: Date, name: String)] = [:]
        for t in transactions where !t.isTransfer {
            let key = t.text.merchantKey
            guard !key.isEmpty, found[key].map({ $0.date < t.date }) ?? true else { continue }
            found[key] = (t.date, names[key] ?? t.text.cleanName)
        }
        return found.map { AskMerchant(key: $0.key, name: $0.value.name) }.sorted { ($0.name, $0.key) < ($1.name, $1.key) }
    }

    /// The rows that make up the figure, newest first. Transfers are never among them. A category that
    /// counts as one result counts by its net of each month, as on Overview.
    func askRows(_ q: AskQuery, calendar: Calendar = .current) -> [Transaction] {
        let interval = q.period.interval(calendar)
        let matching = transactions.filter { t in
            if t.isTransfer { return false }
            if let interval, !(interval.start <= t.date && t.date < interval.end) { return false }
            switch q.target {
            case .all: return true
            case .label(let id): return t.categoryID == id
            case .merchant(let key): return t.text.merchantKey == key
            }
        }
        let newestFirst = { (rows: [Transaction]) in rows.sorted { $0.date > $1.date } }
        if q.measure == .count { return newestFirst(matching.filter { $0.cents < 0 }) }

        struct Group: Hashable { let month: Date; let category: UUID }
        let single = Set(categories.map(\.id).filter { countsAsOneResult($0) })
        var netted: [Group: [Transaction]] = [:]
        var plain: [Transaction] = []
        for t in matching {
            if let c = t.categoryID, single.contains(c) {
                let month = calendar.dateInterval(of: .month, for: t.date)?.start ?? t.date
                netted[Group(month: month, category: c), default: []].append(t)
            } else {
                plain.append(t)
            }
        }
        let wantsSpent = q.measure == .spent
        var out = netted.values.filter { group in
            let net = group.reduce(0) { $0 + $1.cents }
            return wantsSpent ? net < 0 : net > 0
        }.flatMap { $0 }
        if !wantsSpent {
            out += plain.filter { $0.cents > 0 }
        } else if q.target == .all {
            out += plain.filter { $0.cents < 0 }
        } else {
            // For one label or merchant, money back in it reduces what was spent.
            let income = categories.first { $0.role == .income }?.id
            let rows = plain.filter { $0.cents < 0 || ($0.categoryID != nil && $0.categoryID != income) }
            if rows.contains(where: { $0.cents < 0 }) { out += rows }
        }
        return newestFirst(out)
    }

    func askAnswer(_ q: AskQuery, calendar: Calendar = .current) -> AskAnswer {
        func value(_ rows: [Transaction]) -> Int {
            switch q.measure {
            case .count: rows.count
            case .spent: -rows.reduce(0) { $0 + $1.cents }
            case .received: rows.reduce(0) { $0 + $1.cents }
            }
        }
        let rows = askRows(q, calendar: calendar)
        let other = q.period.shifted(q.comparison).map { period in
            var before = q
            before.period = period
            return (period: period, value: value(askRows(before, calendar: calendar)))
        }
        return AskAnswer(query: q, value: value(rows), rows: rows, other: other)
    }

    /// The query in plain words, so that a misunderstanding shows.
    func askWords(_ q: AskQuery, merchants: [AskMerchant]) -> String {
        let measure = switch q.measure {
        case .spent: "Spent"
        case .received: "Received"
        case .count: "Number of payments"
        }
        let target = switch q.target {
        case .all: "everything"
        case .label(let id): "label \(categories.first { $0.id == id }?.name ?? "gone")"
        case .merchant(let key): "at \(merchants.first { $0.key == key }?.name ?? key.cleanName)"
        }
        var out = "\(measure), \(target), \(q.period.title)"
        if let other = q.period.shifted(q.comparison) { out += ", compared with \(other.title)" }
        return out
    }
}

/// How well `title` answers what was typed: 0 starts with it, 1 has words that do, 2 holds it. Nil not at all.
public func askRank(_ typed: String, _ title: String) -> Int? {
    let typed = typed.folded, title = title.folded
    if typed.isEmpty { return 0 }
    if title.hasPrefix(typed) { return 0 }
    let words = AskText.words(title)
    let asked = AskText.words(typed)
    if !asked.isEmpty, asked.allSatisfy({ a in words.contains { $0.hasPrefix(a) } }) { return 1 }
    return title.contains(typed) ? 2 : nil
}
