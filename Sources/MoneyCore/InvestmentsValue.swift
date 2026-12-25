import Foundation

// Every figure about investments, worked out from the data and never stored.

/// Rounding of exact numbers.
enum Exact {
    static func rounded(_ value: Decimal, _ places: Int) -> Decimal {
        var from = value, to = Decimal()
        NSDecimalRound(&to, &from, places, .plain)
        return to
    }
    static func cents(_ value: Decimal) -> Int { NSDecimalNumber(decimal: rounded(value, 0)).intValue }
}

/// What a holding's trades and splits come to. The oldest units are sold first.
struct Ledger {
    struct Lot { var units: Decimal; var cents: Int }
    /// What is held from a day on. `from` is Int.min for a missing date.
    struct State { let from: Int; let units: Decimal; let costCents: Int }

    private(set) var units: Decimal = 0
    private(set) var costCents = 0
    /// Bought less sold, as entered, without splits.
    private(set) var tradedUnits: Decimal = 0
    /// Sales less what the units sold had cost. Standalone fees are not in this.
    private(set) var salesGainCents = 0
    /// A sale asked for more than was held.
    private(set) var short = false
    private(set) var states: [State] = []

    init(_ record: HoldingRecord) {
        enum Event { case split(Decimal), buy(InvestmentTrade), sell(InvestmentTrade) }
        var events: [(day: Int, order: Int, index: Int, what: Event)] = []
        for (i, s) in record.splits.enumerated() { events.append((s.day.number, 0, i, .split(s.ratio))) }
        for (i, t) in record.purchases.enumerated() { events.append((t.day?.number ?? .min, 1, i, .buy(t))) }
        for (i, t) in record.sales.enumerated() { events.append((t.day?.number ?? .min, 2, i, .sell(t))) }
        events.sort { ($0.day, $0.order, $0.index) < ($1.day, $1.order, $1.index) }
        var lots: [Lot] = []
        for event in events {
            switch event.what {
            case .split(let ratio):
                for i in lots.indices { lots[i].units = Exact.rounded(lots[i].units * ratio, 8) }
            case .buy(let t):
                lots.append(Lot(units: t.units, cents: t.euroCents))
                tradedUnits += t.units
            case .sell(let t):
                tradedUnits -= t.units
                var left = t.units, cost = 0
                while left > 0, !lots.isEmpty {
                    if lots[0].units <= left {
                        left -= lots[0].units
                        cost += lots[0].cents
                        lots.removeFirst()
                    } else {
                        // The part's cost is taken from the lot, so that no cent is made or lost.
                        let part = Exact.cents(Decimal(lots[0].cents) * left / lots[0].units)
                        lots[0].units -= left
                        lots[0].cents -= part
                        cost += part
                        left = 0
                    }
                }
                if left > 0 { short = true }
                salesGainCents += t.euroCents - cost
            }
            units = lots.reduce(0) { $0 + $1.units }
            costCents = lots.reduce(0) { $0 + $1.cents }
            states.append(State(from: event.day, units: units, costCents: costCents))
        }
    }

    func state(on day: CalendarDay) -> State {
        states.last { $0.from <= day.number } ?? State(from: .min, units: 0, costCents: 0)
    }
}

public enum PriceSource: String, Sendable {
    case market = "EODHD", typed = "typed by you"
}

/// A unit price as known.
public struct PricePoint: Equatable, Sendable {
    public let day: CalendarDay
    /// In the holding's currency.
    public let price: Decimal
    public let currency: String
    /// Units of the currency for one euro, on the price's day or the last before.
    public let rate: Decimal
    public let source: PriceSource
    /// More than 5 days old.
    public func isOld(today: CalendarDay) -> Bool { today.number - day.number > 5 }
}

extension InvestmentBook {
    /// Units of the currency for one euro on that day, or the last known before it.
    func rate(_ currency: String, on day: CalendarDay) -> (day: CalendarDay, rate: Decimal)? {
        if currency == "EUR" { return (day, 1) }
        let pence = currency == "GBX"
        let wanted = day.description
        guard let kept = rates[pence ? "GBP" : currency],
              let key = kept.keys.filter({ $0 <= wanted }).max(),
              let found = CalendarDay(key), let rate = kept[key].flatMap({ Decimal(string: $0) }), rate > 0 else { return nil }
        return (found, pence ? rate * 100 : rate)
    }

    func converted(_ euroCents: Int, to currency: String, on day: CalendarDay) -> Int? {
        rate(currency, on: day).map { Exact.cents(Decimal(euroCents) * $0.rate) }
    }

    /// Prices that can be turned into euros, oldest first. On the same day the typed one wins.
    func prices(symbol: String?, typed: [String: String], currency: String) -> [PricePoint] {
        var days: [String: (String, PriceSource)] = [:]
        for (day, price) in symbol.flatMap({ closes[$0] }) ?? [:] { days[day] = (price, .market) }
        for (day, price) in typed { days[day] = (price, .typed) }
        return days.keys.sorted().compactMap { key in
            guard let day = CalendarDay(key), let entry = days[key], let price = Decimal(string: entry.0), price > 0,
                  let rate = rate(currency, on: day) else { return nil }
            return PricePoint(day: day, price: price, currency: currency, rate: rate.rate, source: entry.1)
        }
    }
}

/// One holding's units and prices over time.
struct Track {
    let id: UUID
    let record: HoldingRecord
    let ledger: Ledger
    let prices: [PricePoint]

    init(id: UUID, book: InvestmentBook, fallback: Holding) {
        self.init(id: id, book: book, record: book.record(id) ?? HoldingRecord(legacy: fallback))
    }
    init(id: UUID, book: InvestmentBook, record: HoldingRecord) {
        self.id = id
        self.record = record
        ledger = Ledger(record)
        prices = book.prices(symbol: record.symbol, typed: record.typed, currency: record.currency ?? "EUR")
    }

    /// The last price on or before the day.
    func price(on day: CalendarDay) -> PricePoint? {
        var low = 0, high = prices.count
        while low < high {
            let middle = (low + high) / 2
            if prices[middle].day <= day { low = middle + 1 } else { high = middle }
        }
        return low == 0 ? nil : prices[low - 1]
    }

    /// How many units on `day` one unit at the price's day has become.
    private func factor(from priced: CalendarDay, to day: CalendarDay) -> Decimal {
        record.splits.reduce(1) { priced < $1.day && $1.day <= day ? $0 * $1.ratio : $0 }
    }

    /// Stepped: units held that day at the last price known then. Nil before the first price.
    func value(on day: CalendarDay) -> Int? {
        guard let p = price(on: day) else { return nil }
        return Exact.cents(ledger.state(on: day).units * p.price * 100 / (p.rate * factor(from: p.day, to: day)))
    }

    /// Units that many euro cents buy at the price of the day, or of up to 7 days before.
    func units(for euroCents: Int, on day: CalendarDay) -> Decimal? {
        guard let p = price(on: day), day.number - p.day.number <= 7 else { return nil }
        return Exact.rounded(Decimal(euroCents) * p.rate * factor(from: p.day, to: day) / (p.price * 100), 8)
    }

    /// The first day with both a price and something bought.
    var firstDay: CalendarDay? {
        guard let price = prices.first, let state = ledger.states.first(where: { $0.units > 0 }) else { return nil }
        return CalendarDay(number: max(price.day.number, state.from))
    }
}

/// One holding today.
public struct InvestmentPosition: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let units: Decimal
    public let costCents: Int
    /// From the price, or the value typed on the holding while there is none.
    public let valueCents: Int
    public let price: PricePoint?
    public let openGainCents: Int
    /// From sales, less standalone fees.
    public let realisedCents: Int
    public let dividendCents: Int
    /// Some units are worked out, not typed.
    public let estimated: Bool
    public let dateMissing: Bool
    /// Of the whole, 0 to 1.
    public var share: Double
}

public struct InvestmentSummary: Equatable, Sendable {
    public let positions: [InvestmentPosition]
    public let valueCents: Int
    /// Since yesterday, without money put in or taken out today. Nil when nothing was priced yesterday.
    public let changeCents: Int?
    /// 0.01 is one percent.
    public let changeRate: Double?
    public let openGainCents: Int
    public let realisedCents: Int
    public let dividendCents: Int
    public var gainedCents: Int { openGainCents + realisedCents + dividendCents }
    /// Money-weighted return a year, 0.1 is ten percent. Nil until 90 days, or with a date missing.
    public let yearlyRate: Double?
}

public enum InvestmentRange: CaseIterable, Sendable {
    case month, quarter, year, all
    var months: Int? {
        switch self {
        case .month: 1
        case .quarter: 3
        case .year: 12
        case .all: nil
        }
    }
}

public struct InvestmentPoint: Equatable, Sendable {
    public let day: CalendarDay
    public let valueCents: Int
    /// What the units held that day had cost.
    public let putInCents: Int
    /// The same money in the compare fund. Nil without one, or when its prices do not reach back.
    public let compareCents: Int?
}

/// A yearly rate from dated amounts: money out negative, money in positive. Double is for the rate only.
public func yearlyRate(_ flows: [(day: CalendarDay, cents: Int)]) -> Double? {
    guard let first = flows.map(\.day).min(), flows.contains(where: { $0.cents < 0 }),
          flows.contains(where: { $0.cents > 0 }) else { return nil }
    func worth(_ rate: Double) -> Double {
        flows.reduce(0) { $0 + Double($1.cents) / pow(1 + rate, Double($1.day.number - first.number) / 365) }
    }
    var low = -0.9999, high = 1.0
    while worth(low).sign == worth(high).sign, high < 1_000_000 { high *= 10 }
    let lowSign = worth(low).sign
    guard lowSign != worth(high).sign else { return nil }
    for _ in 0..<200 {
        let middle = (low + high) / 2
        if worth(middle).sign == lowSign { low = middle } else { high = middle }
    }
    return (low + high) / 2
}

/// The same euros on the same days, in one fund.
struct Comparison {
    let track: Track

    /// Nil without a fund, or when a purchase has no date or no price of the fund near it.
    init?(book: InvestmentBook, records: [HoldingRecord]) {
        guard let symbol = book.compareSymbol else { return nil }
        var fund = HoldingRecord()
        fund.symbol = symbol
        fund.currency = book.compareCurrency
        for split in (book.marketSplits[symbol] ?? []) + records.filter({ $0.symbol == symbol }).flatMap(\.splits)
            where !fund.splits.contains(where: { $0.day == split.day }) {
            fund.splits.append(split)
        }
        let empty = Track(id: UUID(), book: book, record: fund)
        var flows: [(day: CalendarDay, cents: Int)] = []
        for r in records {
            for t in r.purchases {
                guard let day = t.day else { return nil }
                flows.append((day, t.euroCents))
            }
            for t in r.sales {
                guard let day = t.day else { return nil }
                flows.append((day, -t.euroCents))
            }
        }
        var held: Decimal = 0, last: CalendarDay?
        // Purchases first on a day, so that a sale of the same day has something to sell.
        for flow in flows.sorted(by: { ($0.day.number, -$0.cents) < ($1.day.number, -$1.cents) }) {
            if let last { held *= fund.splits.reduce(1) { last < $1.day && $1.day <= flow.day ? $0 * $1.ratio : $0 } }
            last = flow.day
            guard let units = empty.units(for: abs(flow.cents), on: flow.day) else { return nil }
            if flow.cents >= 0 {
                held += units
                fund.purchases.append(InvestmentTrade(day: flow.day, units: units, totalCents: 0, euroCents: flow.cents))
            } else {
                let sold = min(units, held)
                held -= sold
                fund.sales.append(InvestmentTrade(day: flow.day, units: sold, totalCents: 0, euroCents: -flow.cents))
            }
        }
        track = Track(id: empty.id, book: book, record: fund)
    }
}

public extension VaultData {
    private func tracks(_ book: InvestmentBook) -> [(holding: Holding, track: Track)] {
        holdings.map { ($0, Track(id: $0.id, book: book, fallback: $0)) }
    }

    /// The last price known for a holding on that day.
    func unitPrice(_ id: UUID, on day: CalendarDay) -> PricePoint? {
        holdings.first { $0.id == id }.flatMap { Track(id: id, book: investments, fallback: $0).price(on: day) }
    }

    /// Every price of a holding that can be turned into euros, oldest first.
    func priceHistory(_ id: UUID) -> [PricePoint] {
        holdings.first { $0.id == id }.map { Track(id: id, book: investments, fallback: $0).prices } ?? []
    }

    func investmentSummary(now: Date = .now, calendar: Calendar = .current) -> InvestmentSummary {
        let today = CalendarDay(now, timeZone: calendar.timeZone), yesterday = today.adding(-1)
        let all = tracks(investments)
        var positions: [InvestmentPosition] = []
        var change = 0, base = 0, compared = false
        var flows: [(day: CalendarDay, cents: Int)] = []
        var dateMissing = false
        for (h, t) in all {
            let r = t.record
            // With no units ever held, the typed value stands whatever the price.
            let held = t.ledger.states.contains { $0.units != 0 }
            let value = (held ? t.value(on: today) : nil) ?? h.valueCents
            positions.append(InvestmentPosition(
                id: h.id, units: t.ledger.units, costCents: t.ledger.costCents, valueCents: value, price: t.price(on: today),
                openGainCents: value - t.ledger.costCents,
                realisedCents: t.ledger.salesGainCents - r.fees.reduce(0) { $0 + $1.euroCents },
                dividendCents: r.dividends.reduce(0) { $0 + $1.euroCents },
                estimated: (r.purchases + r.sales).contains(where: \.estimated),
                dateMissing: r.purchases.contains { $0.day == nil }, share: 0))
            if held, let before = t.value(on: yesterday) {
                let bought = r.purchases.reduce(0) { $1.day == today ? $0 + $1.euroCents : $0 }
                let sold = r.sales.reduce(0) { $1.day == today ? $0 + $1.euroCents : $0 }
                change += value - before - bought + sold
                base += before + bought
                compared = true
            }
            for p in r.purchases {
                if let day = p.day { flows.append((day, -p.euroCents)) } else { dateMissing = true }
            }
            flows += r.sales.compactMap { s in s.day.map { ($0, s.euroCents) } }
            flows += r.dividends.map { ($0.day, $0.euroCents) }
            flows += r.fees.map { ($0.day, -$0.euroCents) }
        }
        let total = positions.reduce(0) { $0 + $1.valueCents }
        if total > 0 {
            for i in positions.indices { positions[i].share = Double(positions[i].valueCents) / Double(total) }
        }
        var rate: Double?
        if !dateMissing, let first = flows.map(\.day).min(), today.number - first.number >= 90 {
            rate = yearlyRate(flows + [(today, total)])
        }
        return InvestmentSummary(
            positions: positions, valueCents: total, changeCents: compared ? change : nil,
            changeRate: compared && base > 0 ? Double(change) / Double(base) : nil,
            openGainCents: positions.reduce(0) { $0 + $1.openGainCents },
            realisedCents: positions.reduce(0) { $0 + $1.realisedCents },
            dividendCents: positions.reduce(0) { $0 + $1.dividendCents }, yearlyRate: rate)
    }

    /// The investments' value on a day, from the first known price of each holding. Prepared once,
    /// for asking about many days.
    func investmentValueByDay() -> (CalendarDay) -> Int {
        let priced = tracks(investments).map(\.track).filter { !$0.prices.isEmpty }
        return { day in priced.reduce(0) { $0 + ($1.value(on: day) ?? 0) } }
    }

    /// What the compare fund would be worth today. Nil without one, or when its prices do not reach back.
    func comparisonCents(now: Date = .now, calendar: Calendar = .current) -> Int? {
        let book = investments
        return Comparison(book: book, records: tracks(book).map(\.track.record))?
            .track.value(on: CalendarDay(now, timeZone: calendar.timeZone))
    }

    /// One point a day up to today, from the first day a priced holding was held. Empty without one.
    func investmentHistory(_ range: InvestmentRange, now: Date = .now, calendar: Calendar = .current) -> [InvestmentPoint] {
        let today = CalendarDay(now, timeZone: calendar.timeZone)
        let book = investments
        let all = tracks(book).map(\.track)
        let priced = all.filter { !$0.prices.isEmpty }
        guard var start = priced.compactMap(\.firstDay).min() else { return [] }
        if let months = range.months { start = max(start, today.monthsBefore(months)) }
        guard start <= today else { return [] }
        let fund = Comparison(book: book, records: all.map(\.record))
        return (start.number...today.number).map { number in
            let day = CalendarDay(number: number)
            var value = 0, putIn = 0
            for t in priced {
                guard let v = t.value(on: day) else { continue }
                value += v
                putIn += t.ledger.state(on: day).costCents
            }
            return InvestmentPoint(day: day, valueCents: value, putInCents: putIn, compareCents: fund?.track.value(on: day))
        }
    }
}
