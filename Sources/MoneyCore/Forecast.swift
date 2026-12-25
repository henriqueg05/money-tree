import Foundation

// The balance of current accounts and cash, day by day to the end of next month. An estimate: regular charges,
// regular income and the usual spending of each day of the week. Nothing here is stored.

public struct ForecastDay: Hashable, Sendable {
    public let date: Date
    public let cents: Int
    /// The band around `cents`.
    public let low: Int
    public let high: Int
}

/// An expense the owner is thinking of. Never saved.
public struct PlannedExpense: Hashable, Sendable {
    public var date: Date
    public var cents: Int
    public init(date: Date, cents: Int) { self.date = date; self.cents = cents }
}

public struct Forecast: Sendable {
    /// Today's balance.
    public let startCents: Int
    /// Tomorrow to the last day of next month.
    public let days: [ForecastDay]
    /// The date of the newest row counted.
    public let newestRow: Date

    /// The lowest day of the middle line, the first one when two are as low.
    public var lowest: ForecastDay { days.min { $0.cents < $1.cents }! }

    /// The same forecast with one more expense. One dated today or earlier counts tomorrow.
    public func adding(_ planned: PlannedExpense) -> Forecast {
        let cal = Calendar.current
        let from = max(cal.startOfDay(for: planned.date), cal.startOfDay(for: days[0].date))
        let changed = days.map { d in
            d.date < from ? d : ForecastDay(date: d.date, cents: d.cents - planned.cents,
                                            low: d.low - planned.cents, high: d.high - planned.cents)
        }
        return Forecast(startCents: startCents, days: changed, newestRow: newestRow)
    }
}

/// How far a forecast made before last month would have been off. Differences are real less forecast.
public struct ForecastBacktest: Sendable {
    /// The first day of the month compared.
    public let month: Date
    public let endDifference: Int
    public let largestDifference: Int
    public let largestDate: Date
}

public extension VaultData {
    private var dailyAccounts: [Account] { accounts.filter { $0.kind == .current || $0.kind == .cash } }

    /// Nil with less than 28 days of history.
    func forecast(now: Date = .now) -> Forecast? {
        let cal = Calendar.current
        let daily = Set(dailyAccounts.map(\.id))
        let rows = transactions.filter { daily.contains($0.accountID) }
        let today = cal.startOfDay(for: now)
        func day(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: today)! }
        func number(_ d: Date) -> Int { cal.dateComponents([.day], from: today, to: cal.startOfDay(for: d)).day! }
        var imported = self
        imported.transactions = rows
        let coverage = Coverage(imported, calendar: cal)
        guard let oldest = coverage.first, let newest = coverage.newest else { return nil }

        // Days after the newest imported row are unknown, not days without spending, and so are
        // the days of a month with none.
        let last = min(-1, number(newest))
        let first = max(number(oldest), last - 89)
        let known = first <= last ? (first...last).filter { coverage.hasRows(in: day($0)) } : []
        guard known.count >= 28 else { return nil }

        let month = cal.dateInterval(of: .month, for: now)!.start
        let end = cal.dateInterval(of: .month, for: cal.date(byAdding: .month, value: 1, to: month)!)!.end
        let count = number(end) - 1
        var expected = [Int](repeating: 0, count: count + 1)
        /// Each date from `from` in steps of `unit`. One already due counts tomorrow. `paid` of the first are done.
        /// Nothing on or after `until`, the day a charge was cancelled, and nothing before `since`.
        func schedule(_ cents: Int, from: Date, every unit: DateComponents, paid: Int, overdueDays: Int, until: Date? = nil,
                      since: Date? = nil) {
            var k = 1
            while true {
                let step = DateComponents(month: unit.month.map { $0 * k }, day: unit.day.map { $0 * k })
                let n = number(cal.date(byAdding: step, to: from)!)
                if n > count || until.map({ n >= number($0) }) == true { return }
                if k > paid && n > -overdueDays && since.map({ n >= number($0) }) != false { expected[max(1, n)] += cents }
                k += 1
            }
        }
        /// How many pending rows of a merchant already pay for dates after `from`.
        func paid(_ key: String, after from: Date, days: Int, moneyIn: Bool) -> Int {
            rows.filter {
                $0.isPending && !$0.isTransfer && ($0.cents > 0) == moneyIn && $0.text.merchantKey == key
                    && $0.date.timeIntervalSince(from) > Double(days) / 2 * 86_400
            }.count
        }

        // Regular charges, of these accounts only: what a card pays for is not taken from them here.
        var here = self
        here.transactions = rows
        let listed = here.allSubscriptions(now: now)
        let covered = costKeys
        let kept = subscriptionMarks.stillActive
        for s in listed where s.active && !covered.contains(s.key) {
            // A labelled one already counts its pending charges as the latest.
            // One the owner took back owes nothing for the dates that passed without a charge.
            schedule(-s.cents, from: s.last, every: s.step,
                     paid: s.labelled ? 0 : paid(s.key, after: s.last, days: s.days, moneyIn: false), overdueDays: 40,
                     until: s.cancelled, since: kept[s.key] == nil ? nil : s.next)
        }

        // Regular costs, my part on each date not yet paid. One already due counts tomorrow.
        // A payment from any account, pending or not, pays its date.
        let book = costBook(now: now, calendar: cal, pending: true)
        for due in book.due(from: .distantPast, to: day(count)) { expected[max(1, number(due.date))] -= due.myCents }

        // Regular income.
        let incoming = Dictionary(grouping: rows.filter { $0.cents > 0 && !$0.isTransfer && !$0.isPending }) { $0.text.merchantKey }
        for (key, list) in incoming {
            let l = list.sorted { $0.date < $1.date }
            var run = 1
            while run < l.count {
                let gap = Int((l[l.count - run].date.timeIntervalSince(l[l.count - run - 1].date) / 86_400).rounded())
                guard (26...35).contains(gap) else { break }
                run += 1
            }
            guard run >= 3, let from = l.last?.date, number(from) >= -40 else { continue }
            let amounts = l.suffix(run).map(\.cents).sorted()
            schedule(amounts[amounts.count / 2], from: from, every: .init(month: 1),
                     paid: paid(key, after: from, days: 30, moneyIn: true), overdueDays: 10)
        }

        // Usual spending by day of the week, without the largest day of each.
        // Of a labelled merchant, only the labelled payments are its subscription; the rest is spending.
        let regular = Set(listed.filter { !$0.labelled }.map(\.key))
        let labelled = Set(listed.filter(\.labelled).map(\.key)), labels = subscriptionCategories
        func isCharge(_ t: Transaction) -> Bool {
            let key = t.text.merchantKey
            return regular.contains(key) || (labelled.contains(key) && t.categoryID.map(labels.contains) == true)
        }
        var spentOn: [Int: Int] = [:]
        let costPayments = book.matchedIDs
        for t in rows where t.cents < 0 && !t.isTransfer && !isCharge(t) && !costPayments.contains(t.id) {
            spentOn[number(t.date), default: 0] -= t.cents
        }
        var byWeekday: [Int: [Int]] = [:]
        for n in known { byWeekday[cal.component(.weekday, from: day(n)), default: []].append(spentOn[n] ?? 0) }
        let usual = byWeekday.mapValues { totals -> Int in
            let rest = totals.sorted().dropLast()
            return rest.isEmpty ? 0 : (rest.reduce(0, +) + rest.count / 2) / rest.count
        }
        let squares = known.reduce(0.0) { sum, n in
            let off = Double((spentOn[n] ?? 0) - (usual[cal.component(.weekday, from: day(n))] ?? 0))
            return sum + off * off
        }
        let spread = (squares / Double(known.count)).squareRoot()

        let start = dailyAccounts.reduce(0) { $0 + balance($1) }
        var cents = start
        var days: [ForecastDay] = []
        for n in 1...count {
            let date = day(n)
            cents += expected[n] - (usual[cal.component(.weekday, from: date)] ?? 0)
            let half = Int((spread * Double(n).squareRoot()).rounded())
            days.append(ForecastDay(date: cal.date(bySettingHour: 12, minute: 0, second: 0, of: date)!,
                                    cents: cents, low: cents - half, high: cents + half))
        }
        return Forecast(startCents: start, days: days, newestRow: newest)
    }

    /// Makes last month's forecast again from the rows there were before it, and compares it with what happened.
    /// Nil when the history before it is too short, or the imports do not cover last month in full.
    func forecastBacktest(now: Date = .now) -> ForecastBacktest? {
        let cal = Calendar.current
        let thisMonth = cal.dateInterval(of: .month, for: now)!.start
        let month = cal.date(byAdding: .month, value: -1, to: thisMonth)!
        let cut = cal.date(byAdding: .hour, value: -12, to: month)!
        let daily = Set(dailyAccounts.map(\.id))
        let rows = transactions.filter { daily.contains($0.accountID) }
        var all = self
        all.transactions = rows
        let coverage = Coverage(all, calendar: cal)
        // The history before it may start within a month, so only the end of last month is asked about.
        guard let newest = coverage.newest, coverage.hasRows(in: month),
              newest >= cal.date(byAdding: .day, value: -Coverage.endDays, to: thisMonth)!
                || coverage.covers(month, now: now) else { return nil }
        var then = self
        then.transactions = rows.filter { $0.date < month }
        guard let forecast = then.forecast(now: cut) else { return nil }

        var real = dailyAccounts.reduce(0) { $0 + then.balance($1) }
        let later = Dictionary(grouping: rows.filter { $0.date >= month && $0.date < thisMonth }) { cal.startOfDay(for: $0.date) }
        var end = 0, largest = 0, largestDate = month
        for d in forecast.days where d.date < thisMonth {
            real += later[cal.startOfDay(for: d.date)]?.reduce(0) { $0 + $1.cents } ?? 0
            end = real - d.cents
            if abs(end) > abs(largest) || d.date < cal.date(byAdding: .day, value: 1, to: month)! {
                largest = end; largestDate = d.date
            }
        }
        return ForecastBacktest(month: month, endDifference: end, largestDifference: largest, largestDate: largestDate)
    }
}
