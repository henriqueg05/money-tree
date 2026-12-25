import Foundation

// What the screens show, worked out from the data. Nothing here changes the data.
// Amounts are whole cents, as everywhere else.

// MARK: Filters

public enum LabelFilter: Equatable { case any, none, category(UUID) }

public struct RowFilter: Equatable {
    public var period: DateInterval?
    public var account: UUID?
    public var label = LabelFilter.any
    public var onlyPending = false
    public var minCents: Int?
    public var maxCents: Int?
    public var search = ""
    public init() {}
    /// Anything set away from the default.
    public var isActive: Bool { self != RowFilter() }
}

// MARK: Day groups

public struct DayGroup: Equatable, Identifiable {
    /// The start of the day.
    public let day: Date
    public let rows: [Transaction]
    /// Transfers left out.
    public let totalCents: Int
    public var id: Date { day }
    public init(day: Date, rows: [Transaction], totalCents: Int) {
        self.day = day; self.rows = rows; self.totalCents = totalCents
    }
}

// MARK: Net worth history

public struct WorthPoint: Equatable {
    public let date: Date
    public let cents: Int
    public init(date: Date, cents: Int) { self.date = date; self.cents = cents }
}

// MARK: What needs the owner

public enum Need: Equatable {
    case unlabelled(count: Int)
    case stalePending(count: Int)
    /// The app minus the bank.
    case balanceMismatch(account: UUID, differenceCents: Int)
    case consent(daysLeft: Int)
    case overBudget(category: UUID, overCents: Int)
    case priceRise(name: String, fromCents: Int, toCents: Int)
}

public extension VaultData {
    /// Signed sum of the rows. Transfers are left out, because they move money between accounts.
    static func total(of rows: [Transaction]) -> Int {
        rows.reduce(0) { $1.isTransfer ? $0 : $0 + $1.cents }
    }

    /// The rows that match, newest first. Search looks at the bank's text, the note and the name shown.
    func filtered(_ f: RowFilter) -> [Transaction] {
        let names = merchantNames
        let q = f.search.folded
        return transactions.filter { t in
            if let p = f.period, !(p.start <= t.date && t.date < p.end) { return false }
            if let a = f.account, t.accountID != a { return false }
            switch f.label {
            case .any: break
            case .none: if t.categoryID != nil || t.isTransfer { return false }
            case .category(let id): if t.categoryID != id { return false }
            }
            if f.onlyPending && !t.isPending { return false }
            let size = abs(t.cents)
            if let m = f.minCents, size < m { return false }
            if let m = f.maxCents, size > m { return false }
            if !q.isEmpty {
                let shown = names[t.text.merchantKey] ?? t.text.cleanName
                guard t.text.folded.contains(q) || t.note.folded.contains(q) || shown.folded.contains(q) else { return false }
            }
            return true
        }.sorted { $0.date > $1.date }
    }

    /// The rows grouped by day, newest day first. Rows keep the order they were given in, within a day.
    static func dayGroups(_ rows: [Transaction]) -> [DayGroup] {
        let cal = Calendar.current
        var days: [Date] = []
        var byDay: [Date: [Transaction]] = [:]
        for t in rows {
            let day = cal.startOfDay(for: t.date)
            if byDay[day] == nil { days.append(day) }
            byDay[day, default: []].append(t)
        }
        return days.sorted(by: >).map { day in
            let list = byDay[day] ?? []
            return DayGroup(day: day, rows: list, totalCents: total(of: list))
        }
    }

    /// Accounts, plus investments from the first price known of each; a holding with none is left out.
    /// One point at the end of each past month, then one dated `now`. With `months`, only that many
    /// month ends. Never starts before the month of the earliest transaction. Pending rows count.
    func netWorthHistory(months: Int?, now: Date = .now) -> [WorthPoint] {
        let cal = Calendar.current
        guard let earliest = transactions.map(\.date).min(),
              let thisMonth = cal.dateInterval(of: .month, for: now)?.start,
              let firstMonth = cal.dateInterval(of: .month, for: earliest)?.start else { return [] }
        let ids = Set(accounts.map(\.id))
        let rows = transactions.filter { ids.contains($0.accountID) }.sorted { $0.date < $1.date }
        var running = accounts.reduce(0) { $0 + $1.openingCents }
        var next = 0
        let invested = investmentValueByDay()
        func investedCents(_ date: Date) -> Int { invested(CalendarDay(date, timeZone: cal.timeZone)) }
        // Adds the rows dated before `end`, then reads the total. The points come in date order, so one pass is enough.
        func worth(before end: Date) -> Int {
            while next < rows.count, rows[next].date < end {
                running += rows[next].cents
                next += 1
            }
            return running
        }
        var start = firstMonth
        if let m = months, let from = cal.date(byAdding: .month, value: -max(0, m), to: thisMonth) {
            start = max(firstMonth, from)
        }
        var points: [WorthPoint] = []
        var month = start
        while month < thisMonth {
            guard let interval = cal.dateInterval(of: .month, for: month),
                  let lastDay = cal.date(byAdding: .day, value: -1, to: interval.end) else { break }
            points.append(WorthPoint(date: cal.startOfDay(for: lastDay), cents: worth(before: interval.end) + investedCents(lastDay)))
            month = interval.end
        }
        let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now
        points.append(WorthPoint(date: now, cents: worth(before: tomorrow) + investedCents(now)))
        return points
    }

    /// What the owner should look at, in this order, at most four. Empty when there is nothing.
    func needsYou(now: Date = .now) -> [Need] {
        let cal = Calendar.current
        var out: [Need] = []
        let unlabelled = transactions.filter { $0.categoryID == nil && !$0.isTransfer }.count
        if unlabelled > 0 { out.append(Need.unlabelled(count: unlabelled)) }
        let stale = transactions.filter { $0.isStale(now: now) }.count
        if stale > 0 { out.append(Need.stalePending(count: stale)) }
        // Compared the way the Bank screen compares: only imported accounts with a bank balance.
        for link in bank?.links ?? [] {
            guard let id = bankTarget(link), let atBank = link.bankCents,
                  let account = accounts.first(where: { $0.id == id }) else { continue }
            let app = bookedBalance(account)
            if app != atBank { out.append(Need.balanceMismatch(account: id, differenceCents: app - atBank)) }
        }
        if let ends = bank?.consentEnds {
            switch BankRules.consent(ends: ends, now: now) {
            case .fine: break
            case .ended: out.append(Need.consent(daysLeft: 0))
            case .endsSoon:
                let days = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: ends)).day ?? 0
                out.append(Need.consent(daysLeft: max(0, days)))
            }
        }
        let spent = spentByCategory(now)
        let over = categories.enumerated().compactMap { i, c -> (order: Int, id: UUID, cents: Int)? in
            guard let budget = c.budgetCents, let s = spent[c.id], s > budget else { return nil }
            return (i, c.id, s - budget)
        }.sorted { $0.cents != $1.cents ? $0.cents > $1.cents : $0.order < $1.order }
        out += over.map { Need.overBudget(category: $0.id, overCents: $0.cents) }
        for s in subscriptions(now: now) where s.priceRise {
            out.append(Need.priceRise(name: merchantNames[s.key] ?? s.name, fromCents: s.previousCents, toCents: s.cents))
        }
        return Array(out.prefix(4))
    }
}
