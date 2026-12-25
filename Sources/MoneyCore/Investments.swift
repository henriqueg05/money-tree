import Foundation

// Investments: what the owner bought, sold and received, and the prices known, kept in its own section.
// `VaultData.holdings` stays the list of holdings. Units and prices are Decimal, money is whole cents.

private let investmentsSection = "investments"

/// A day on the calendar, without a time or a time zone. Written as "yyyy-MM-dd".
public struct CalendarDay: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    /// Days since 1 January 1970.
    public let number: Int
    public init(number: Int) { self.number = number }

    public init(_ year: Int, _ month: Int, _ day: Int) {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month > 2 ? month - 3 : month + 9) + 2) / 5 + day - 1
        number = era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468
    }

    /// The day it is at that moment in that time zone.
    public init(_ date: Date, timeZone: TimeZone = .current) {
        number = Int(((date.timeIntervalSince1970 + Double(timeZone.secondsFromGMT(for: date))) / 86_400).rounded(.down))
    }

    /// Nil unless the text is a real day written "yyyy-MM-dd".
    public init?(_ text: String) {
        let p = text.split(separator: "-", omittingEmptySubsequences: false)
        guard p.count == 3, p[0].count == 4, p[1].count == 2, p[2].count == 2,
              let y = Int(p[0]), let m = Int(p[1]), let d = Int(p[2]) else { return nil }
        self.init(y, m, d)
        guard description == text else { return nil }
    }

    public var parts: (year: Int, month: Int, day: Int) {
        let z = number + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let m = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, doy - (153 * mp + 2) / 5 + 1)
    }

    public var description: String {
        let p = parts
        return String(format: "%04d-%02d-%02d", p.year, p.month, p.day)
    }

    public func adding(_ days: Int) -> CalendarDay { CalendarDay(number: number + days) }

    /// The same day that many months earlier, or that month's last day when it is shorter.
    public func monthsBefore(_ months: Int) -> CalendarDay {
        let p = parts
        let index = p.year * 12 + p.month - 1 - months
        let year = index / 12, month = index % 12 + 1
        let next = CalendarDay((index + 1) / 12, (index + 1) % 12 + 1, 1)
        let first = CalendarDay(year, month, 1)
        return first.adding(min(p.day, next.number - first.number) - 1)
    }

    public static func < (a: CalendarDay, b: CalendarDay) -> Bool { a.number < b.number }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        guard let day = CalendarDay(try c.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Not a day.")
        }
        self = day
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }
}

/// A Decimal written as text, so that no digit is lost on the way to the file and back.
@propertyWrapper public struct AsText: Codable, Hashable, Sendable {
    public var wrappedValue: Decimal
    public init(wrappedValue: Decimal) { self.wrappedValue = wrappedValue }
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        guard let value = Decimal(string: try c.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Not a number.")
        }
        wrappedValue = value
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode("\(wrappedValue)")
    }
}

/// A purchase or a sale.
public struct InvestmentTrade: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    /// Nil when the date is missing: a holding typed before trades were kept.
    public var day: CalendarDay?
    @AsText public var units: Decimal
    /// In `currency`.
    public var totalCents: Int
    /// In euro cents.
    public var feesCents: Int
    public var currency: String
    /// Actually paid, or received, in euros, fees included.
    public var euroCents: Int
    /// The units were worked out from the day's price, not typed.
    public var estimated: Bool
    /// The imported row it came from, so that it is not imported twice.
    public var source: String?
    public init(id: UUID = UUID(), day: CalendarDay?, units: Decimal, totalCents: Int, feesCents: Int = 0,
                currency: String = "EUR", euroCents: Int, estimated: Bool = false) {
        self.id = id; self.day = day; _units = AsText(wrappedValue: units); self.totalCents = totalCents
        self.feesCents = feesCents; self.currency = currency; self.euroCents = euroCents; self.estimated = estimated
    }
}

/// A dividend, or a fee that belongs to no trade.
public struct InvestmentEntry: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var day: CalendarDay
    public var euroCents: Int
    /// The imported row it came from.
    public var source: String?
    public init(id: UUID = UUID(), day: CalendarDay, euroCents: Int) {
        self.id = id; self.day = day; self.euroCents = euroCents
    }
}

public struct InvestmentSplit: Codable, Hashable, Sendable {
    public var day: CalendarDay
    /// Units after for each unit before: 2 for two-for-one.
    @AsText public var ratio: Decimal
    /// The imported row it came from.
    public var source: String?
    public init(day: CalendarDay, ratio: Decimal) { self.day = day; _ratio = AsText(wrappedValue: ratio) }
}

/// What is kept about one holding, beside the `Holding` itself.
public struct HoldingRecord: Codable, Equatable, Sendable {
    /// CODE.EXCHANGE
    public var symbol: String?
    public var exchange: String?
    /// The currency its prices are in. Nil means EUR.
    public var currency: String?
    public var isin: String?
    public var purchases: [InvestmentTrade] = []
    public var sales: [InvestmentTrade] = []
    public var dividends: [InvestmentEntry] = []
    public var fees: [InvestmentEntry] = []
    public var splits: [InvestmentSplit] = []
    /// Unit prices typed by the owner: day to decimal text.
    public var typed: [String: String] = [:]
    public init() {}

    /// A holding without a record is one purchase of which the date is missing.
    init(legacy h: Holding) {
        let units = Decimal(string: "\(h.quantity)") ?? 0
        if units != 0 || h.costCents != 0 {
            purchases = [InvestmentTrade(id: h.id, day: nil, units: units, totalCents: h.costCents, euroCents: h.costCents)]
        }
    }
}

/// Two closes too far apart to believe without asking: a split, or a real move.
public struct SplitQuestion: Codable, Equatable, Sendable {
    public var symbol: String
    public var day: CalendarDay
    @AsText public var before: Decimal
    @AsText public var after: Decimal
    public init(symbol: String, day: CalendarDay, before: Decimal, after: Decimal) {
        self.symbol = symbol; self.day = day
        _before = AsText(wrappedValue: before); _after = AsText(wrappedValue: after)
    }
}

/// Price requests made in one GMT day.
public struct CallCount: Codable, Equatable, Sendable {
    public var day: CalendarDay
    public var used: Int
    /// Of those, made by refreshes.
    public var refresh: Int
}

/// The section as stored.
public struct InvestmentBook: Codable, Equatable, Sendable {
    /// By the holding's id.
    public var records: [String: HoldingRecord] = [:]
    /// By symbol, then day: the service's close as decimal text.
    public var closes: [String: [String: String]] = [:]
    /// By currency, then day: units of it for one euro.
    public var rates: [String: [String: String]] = [:]
    /// Splits the owner confirmed, by symbol.
    public var marketSplits: [String: [InvestmentSplit]] = [:]
    public var compareSymbol: String?
    public var compareCurrency: String?
    public var calls: CallCount?
    public var lastRefresh: Date?
    public var questions: [SplitQuestion] = []
    /// By symbol, the days already answered.
    public var answered: [String: [CalendarDay]] = [:]
    public init() {}

    public func record(_ id: UUID) -> HoldingRecord? { records[id.uuidString] }
}

public extension VaultData {
    /// Empty when there is none, or when it cannot be read; then nothing is written over it either.
    var investments: InvestmentBook {
        (try? sections.value(InvestmentBook.self, for: investmentsSection)) ?? InvestmentBook()
    }

    func holdingRecord(_ h: Holding) -> HoldingRecord { investments.record(h.id) ?? HoldingRecord(legacy: h) }

    @discardableResult
    internal mutating func editBook(_ body: (inout InvestmentBook) -> Bool) -> Bool {
        do {
            var book = try sections.value(InvestmentBook.self, for: investmentsSection) ?? InvestmentBook()
            guard body(&book) else { return false }
            try sections.set(book, for: investmentsSection)
            return true
        } catch { return false }
    }

    /// Changes one holding's record and writes the holding's own figures to match. Refused when
    /// the change would leave a sale of more than was held.
    private mutating func editHolding(_ id: UUID, now: Date, calendar: Calendar,
                                      _ body: (inout InvestmentBook, inout HoldingRecord) -> Bool) -> Bool {
        guard let i = holdings.firstIndex(where: { $0.id == id }) else { return false }
        let h = holdings[i]
        var before = Ledger(HoldingRecord()), after = before
        let done = editBook { book in
            var record = book.record(id) ?? HoldingRecord(legacy: h)
            before = Ledger(record)
            guard body(&book, &record) else { return false }
            after = Ledger(record)
            guard !after.short else { return false }
            book.records[id.uuidString] = record
            return true
        }
        guard done else { return false }
        writeBack(id, before: before, after: after, now: now, calendar: calendar)
        return true
    }

    /// Keeps `quantity`, `costCents`, `valueCents` and `updated` right, for `investedCents` and older versions.
    /// Without a price the typed value stays, grown by what was bought and cut by the share sold.
    internal mutating func writeBack(_ id: UUID, before: Ledger, after: Ledger, now: Date, calendar: Calendar) {
        guard let i = holdings.firstIndex(where: { $0.id == id }) else { return }
        var h = holdings[i]
        let today = CalendarDay(now, timeZone: calendar.timeZone)
        // With no units before or after, a price says nothing about the typed value.
        if after.units != 0 || before.units != 0,
           let priced = Track(id: id, book: investments, fallback: h).value(on: today) {
            h.valueCents = priced
        } else if after.units == 0 {
            if before.units != 0 { h.valueCents = 0 }
        } else if after.tradedUnits != before.tradedUnits {
            if after.units > before.units {
                h.valueCents += after.costCents - before.costCents
            } else if before.units > 0 {
                h.valueCents = Exact.cents(Decimal(h.valueCents) * after.units / before.units)
            }
        }
        h.quantity = NSDecimalNumber(decimal: after.units).doubleValue
        h.costCents = after.costCents
        if h != holdings[i] {
            h.updated = now
            holdings[i] = h
        }
    }

    // MARK: Holdings

    /// A new holding with nothing bought yet. Nil when the name is empty.
    @discardableResult
    mutating func addHolding(name: String, symbol: String? = nil, exchange: String? = nil, currency: String? = nil,
                             isin: String? = nil, now: Date = .now) -> UUID? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let h = Holding(name: name, quantity: 0, costCents: 0, valueCents: 0, updated: now)
        guard editBook({ book in
            var r = HoldingRecord()
            r.symbol = symbol; r.exchange = exchange; r.currency = currency; r.isin = isin
            r.splits = symbol.flatMap { book.marketSplits[$0] } ?? []
            book.records[h.id.uuidString] = r
            return true
        }) else { return nil }
        holdings.append(h)
        return h.id
    }

    /// Only the name changes. Refused when it is empty.
    @discardableResult
    mutating func renameHolding(_ id: UUID, to name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let i = holdings.firstIndex(where: { $0.id == id }) else { return false }
        holdings[i].name = name
        return true
    }

    mutating func removeHolding(_ id: UUID) {
        holdings.removeAll { $0.id == id }
        if investments.record(id) != nil { editBook { $0.records[id.uuidString] = nil; return true } }
    }

    @discardableResult
    mutating func setHoldingIdentity(_ id: UUID, symbol: String?, exchange: String?, currency: String?, isin: String?,
                                     now: Date = .now, calendar: Calendar = .current) -> Bool {
        editHolding(id, now: now, calendar: calendar) { book, r in
            r.symbol = symbol; r.exchange = exchange; r.currency = currency; r.isin = isin
            for s in symbol.flatMap({ book.marketSplits[$0] }) ?? [] where !r.splits.contains(where: { $0.day == s.day }) {
                r.splits.append(s)
            }
            return true
        }
    }

    // MARK: Trades

    /// Units for that many euros at the day's price. Nil without a price on the day or in the 7 days before.
    func proposedUnits(_ id: UUID, day: CalendarDay, euroCents: Int, feesCents: Int = 0) -> Decimal? {
        guard let h = holdings.first(where: { $0.id == id }), euroCents > feesCents else { return nil }
        return Track(id: id, book: investments, fallback: h).units(for: euroCents - feesCents, on: day)
    }

    /// With `units` nil they are proposed from the day's price and marked as estimated; refused when
    /// there is no price to propose from. `totalCents` is in the holding's currency.
    @discardableResult
    mutating func addPurchase(_ id: UUID, day: CalendarDay, euroCents: Int, feesCents: Int = 0, units: Decimal? = nil,
                              totalCents: Int? = nil, now: Date = .now, calendar: Calendar = .current) -> UUID? {
        guard euroCents >= 0, feesCents >= 0,
              let count = units ?? proposedUnits(id, day: day, euroCents: euroCents, feesCents: feesCents),
              count > 0 else { return nil }
        var trade = InvestmentTrade(day: day, units: count, totalCents: 0, feesCents: feesCents,
                                    euroCents: euroCents, estimated: units == nil)
        let done = editHolding(id, now: now, calendar: calendar) { book, r in
            trade.currency = r.currency ?? "EUR"
            trade.totalCents = totalCents ?? book.converted(euroCents, to: trade.currency, on: day) ?? 0
            r.purchases.append(trade)
            return true
        }
        return done ? trade.id : nil
    }

    /// `euroCents` is what arrived, after fees. Refused when more than was held on that day.
    @discardableResult
    mutating func addSale(_ id: UUID, day: CalendarDay, euroCents: Int, units: Decimal, feesCents: Int = 0,
                          totalCents: Int? = nil, now: Date = .now, calendar: Calendar = .current) -> UUID? {
        guard euroCents >= 0, feesCents >= 0, units > 0 else { return nil }
        var trade = InvestmentTrade(day: day, units: units, totalCents: 0, feesCents: feesCents, euroCents: euroCents)
        let done = editHolding(id, now: now, calendar: calendar) { book, r in
            trade.currency = r.currency ?? "EUR"
            trade.totalCents = totalCents ?? book.converted(euroCents, to: trade.currency, on: day) ?? 0
            r.sales.append(trade)
            return true
        }
        return done ? trade.id : nil
    }

    /// The exact units from the owner: no longer an estimate.
    @discardableResult
    mutating func setUnits(_ units: Decimal, trade: UUID, of id: UUID, now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard units > 0 else { return false }
        return editHolding(id, now: now, calendar: calendar) { _, r in
            if let i = r.purchases.firstIndex(where: { $0.id == trade }) {
                r.purchases[i].units = units; r.purchases[i].estimated = false
            } else if let i = r.sales.firstIndex(where: { $0.id == trade }) {
                r.sales[i].units = units; r.sales[i].estimated = false
            } else { return false }
            return true
        }
    }

    /// Removes a purchase, sale, dividend or fee.
    @discardableResult
    mutating func removeInvestmentEntry(_ entry: UUID, of id: UUID, now: Date = .now, calendar: Calendar = .current) -> Bool {
        editHolding(id, now: now, calendar: calendar) { _, r in
            let count = r.purchases.count + r.sales.count + r.dividends.count + r.fees.count
            r.purchases.removeAll { $0.id == entry }
            r.sales.removeAll { $0.id == entry }
            r.dividends.removeAll { $0.id == entry }
            r.fees.removeAll { $0.id == entry }
            return r.purchases.count + r.sales.count + r.dividends.count + r.fees.count < count
        }
    }

    /// Income of the holding.
    @discardableResult
    mutating func addDividend(_ id: UUID, day: CalendarDay, euroCents: Int, now: Date = .now, calendar: Calendar = .current) -> UUID? {
        guard euroCents > 0 else { return nil }
        let entry = InvestmentEntry(day: day, euroCents: euroCents)
        return editHolding(id, now: now, calendar: calendar) { _, r in r.dividends.append(entry); return true } ? entry.id : nil
    }

    @discardableResult
    mutating func addInvestmentFee(_ id: UUID, day: CalendarDay, euroCents: Int, now: Date = .now, calendar: Calendar = .current) -> UUID? {
        guard euroCents > 0 else { return nil }
        let entry = InvestmentEntry(day: day, euroCents: euroCents)
        return editHolding(id, now: now, calendar: calendar) { _, r in r.fees.append(entry); return true } ? entry.id : nil
    }

    /// One split per day: a second one replaces the first.
    @discardableResult
    mutating func addSplit(_ id: UUID, day: CalendarDay, ratio: Decimal, now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard ratio > 0 else { return false }
        return editHolding(id, now: now, calendar: calendar) { _, r in
            r.splits.removeAll { $0.day == day }
            r.splits.append(InvestmentSplit(day: day, ratio: ratio))
            return true
        }
    }

    // MARK: Typed prices

    /// A unit price from the owner, in the holding's currency. With nil, the day's typed price goes.
    @discardableResult
    mutating func typePrice(_ price: Decimal?, of id: UUID, day: CalendarDay, now: Date = .now, calendar: Calendar = .current) -> Bool {
        if let price, price <= 0 { return false }
        return editHolding(id, now: now, calendar: calendar) { _, r in
            r.typed[day.description] = price.map { "\($0)" }
            return true
        }
    }

    /// The index fund to compare with, or none.
    @discardableResult
    mutating func setCompareFund(_ symbol: String?, currency: String? = nil) -> Bool {
        editBook { book in
            book.compareSymbol = symbol; book.compareCurrency = symbol == nil ? nil : currency
            return true
        }
    }
}
