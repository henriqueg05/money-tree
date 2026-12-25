import Foundation

// When prices are asked for, which ones, and what is done with the answers. Nothing here reaches
// the network: a request is a symbol and nothing else.

public enum PriceRules {
    public static let dailyCalls = 20
    /// The rest are kept for searches.
    public static let refreshCalls = 17

    /// Due when the last refresh is older than the latest local 23:00.
    public static func isDue(last: Date?, now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard let last else { return true }
        guard var evening = calendar.date(bySettingHour: 23, minute: 0, second: 0, of: now) else { return false }
        if evening > now { evening = calendar.date(byAdding: .day, value: -1, to: evening) ?? evening }
        return last < evening
    }

    public static func rateSymbol(_ currency: String) -> String { "EUR\(currency).FOREX" }

    static func rateCurrency(_ symbol: String) -> String? {
        symbol.count == 12 && symbol.hasPrefix("EUR") && symbol.hasSuffix(".FOREX") ? String(symbol.dropFirst(3).prefix(3)) : nil
    }

    static var gmt: TimeZone { TimeZone(secondsFromGMT: 0)! }
}

public struct DayClose: Equatable, Sendable {
    public var day: CalendarDay
    public var close: Decimal
    public init(day: CalendarDay, close: Decimal) { self.day = day; self.close = close }
}

public enum PriceReply: Equatable, Sendable {
    case closes([DayClose])
    case failed
    case wrongKey
    case limitReached
}

public enum SplitAnswer: Equatable, Sendable {
    /// Units after for each unit before.
    case split(Decimal)
    case realMove
}

extension InvestmentBook {
    func callsToday(_ now: Date) -> CallCount {
        let day = CalendarDay(now, timeZone: PriceRules.gmt)
        if let calls, calls.day == day { return calls }
        return CallCount(day: day, used: 0, refresh: 0)
    }

    private func splitRecorded(_ symbol: String, after previous: CalendarDay, through day: CalendarDay) -> Bool {
        let splits = (marketSplits[symbol] ?? []) + records.values.filter { $0.symbol == symbol }.flatMap(\.splits)
        return splits.contains { (previous < $0.day && $0.day <= day) || abs($0.day.number - day.number) <= 7 }
    }

    /// One close per day, so that history grows beyond what one answer holds. A jump of more than
    /// 40 percent with no split on record stops there and asks.
    mutating func apply(_ fetched: [DayClose], for symbol: String) {
        let ordered = fetched.filter { $0.close > 0 }.sorted { $0.day < $1.day }
        if let currency = PriceRules.rateCurrency(symbol) {
            for c in ordered { rates[currency, default: [:]][c.day.description] = "\(c.close)" }
            return
        }
        var kept = closes[symbol] ?? [:]
        var keys = kept.keys.sorted()
        for c in ordered {
            let key = c.day.description
            if kept[key] != "\(c.close)", !(answered[symbol] ?? []).contains(c.day),
               let before = keys.last(where: { $0 < key }), let previousDay = CalendarDay(before),
               let previous = kept[before].flatMap({ Decimal(string: $0) }),
               abs(c.close - previous) * 10 > previous * 4,
               !splitRecorded(symbol, after: previousDay, through: c.day) {
                if !questions.contains(where: { $0.symbol == symbol }) {
                    questions.append(SplitQuestion(symbol: symbol, day: c.day, before: previous, after: c.close))
                }
                break
            }
            if kept.updateValue("\(c.close)", forKey: key) == nil {
                keys.insert(key, at: keys.firstIndex { $0 > key } ?? keys.endIndex)
            }
        }
        if !kept.isEmpty { closes[symbol] = kept }
    }
}

public extension VaultData {
    func priceRefreshIsDue(now: Date = .now, calendar: Calendar = .current) -> Bool {
        PriceRules.isDue(last: investments.lastRefresh, now: now, calendar: calendar)
    }

    /// For searches: whatever is left today.
    func priceCallsLeft(now: Date = .now) -> Int {
        max(0, PriceRules.dailyCalls - investments.callsToday(now).used)
    }

    /// What a refresh would ask for now, in order: currencies, then the symbols whose newest price is oldest.
    func priceRequests(now: Date = .now) -> [String] {
        let book = investments
        var currencies: [String] = [], symbols: [String] = []
        func need(_ currency: String?) {
            var c = currency ?? "EUR"
            if c == "GBX" { c = "GBP" }
            if c != "EUR", !currencies.contains(c) { currencies.append(c) }
        }
        func want(_ symbol: String?) {
            guard let symbol, !symbol.isEmpty, !symbols.contains(symbol),
                  !book.questions.contains(where: { $0.symbol == symbol }) else { return }
            symbols.append(symbol)
        }
        for h in holdings {
            guard let r = book.record(h.id), r.sales.isEmpty || Ledger(r).units > 0 else { continue }
            need(r.currency)
            want(r.symbol)
        }
        if book.compareSymbol != nil {
            need(book.compareCurrency)
            want(book.compareSymbol)
        }
        // Never priced sorts first, as an empty text is before every day.
        let ordered = symbols.enumerated().sorted {
            (book.closes[$0.element]?.keys.max() ?? "", $0.offset) < (book.closes[$1.element]?.keys.max() ?? "", $1.offset)
        }.map(\.element)
        let calls = book.callsToday(now)
        let allowed = max(0, min(PriceRules.refreshCalls - calls.refresh, PriceRules.dailyCalls - calls.used))
        return Array((currencies.map(PriceRules.rateSymbol) + ordered).prefix(allowed))
    }

    /// For a restored copy, which holds an older count: requests made since still count.
    mutating func keepPriceCalls(from current: VaultData) {
        guard let kept = current.investments.calls else { return }
        editBook { book in
            if let calls = book.calls, (calls.day, calls.used) >= (kept.day, kept.used) { return false }
            book.calls = kept
            return true
        }
    }

    /// Counts a request before it is made, whatever comes of it. False when none is left.
    @discardableResult
    mutating func countPriceCall(search: Bool, now: Date = .now) -> Bool {
        editBook { book in
            var calls = book.callsToday(now)
            guard calls.used < PriceRules.dailyCalls, search || calls.refresh < PriceRules.refreshCalls else { return false }
            calls.used += 1
            if !search { calls.refresh += 1 }
            book.calls = calls
            return true
        }
    }

    /// Takes in one answer. False when the run must stop: a wrong key, or the service's limit.
    @discardableResult
    mutating func applyPrices(_ reply: PriceReply, for symbol: String, now: Date = .now, calendar: Calendar = .current) -> Bool {
        switch reply {
        case .failed: return true
        case .wrongKey: return false
        case .limitReached:
            editBook { book in
                var calls = book.callsToday(now)
                calls.used = PriceRules.dailyCalls
                book.calls = calls
                return true
            }
            return false
        case .closes(let fetched):
            if editBook({ $0.apply(fetched, for: symbol); return true }) { revalueHoldings(now: now, calendar: calendar) }
            return true
        }
    }

    /// A run that was not stopped is over.
    mutating func finishPriceRefresh(now: Date = .now) {
        editBook { $0.lastRefresh = now; return true }
    }

    /// The owner's answer to a jump in price. Refused when a split would leave a sale of more than was held.
    @discardableResult
    mutating func answerSplitQuestion(symbol: String, day: CalendarDay, _ answer: SplitAnswer,
                                      now: Date = .now, calendar: Calendar = .current) -> Bool {
        var changed: [(id: UUID, before: Ledger, after: Ledger)] = []
        let held = holdings
        let done = editBook { book in
            guard let q = book.questions.firstIndex(where: { $0.symbol == symbol && $0.day == day }) else { return false }
            if case .split(let ratio) = answer {
                guard ratio > 0 else { return false }
                let split = InvestmentSplit(day: day, ratio: ratio)
                for h in held {
                    var r = book.record(h.id) ?? HoldingRecord(legacy: h)
                    guard r.symbol == symbol, !r.splits.contains(where: { $0.day == day }) else { continue }
                    let before = Ledger(r)
                    r.splits.append(split)
                    let after = Ledger(r)
                    guard !after.short else { return false }
                    book.records[h.id.uuidString] = r
                    changed.append((h.id, before, after))
                }
                book.marketSplits[symbol, default: []].append(split)
            }
            book.answered[symbol, default: []].append(day)
            book.questions.remove(at: q)
            return true
        }
        guard done else { return false }
        for c in changed { writeBack(c.id, before: c.before, after: c.after, now: now, calendar: calendar) }
        return true
    }

    /// Writes today's value on every holding that has a price.
    private mutating func revalueHoldings(now: Date, calendar: Calendar) {
        let book = investments
        for h in holdings {
            guard let r = book.record(h.id) else { continue }
            let ledger = Ledger(r)
            writeBack(h.id, before: ledger, after: ledger, now: now, calendar: calendar)
        }
    }
}
