import Foundation
import MarketShared
import MoneyCore

// Live prices. What is known while unlocked is in Store, and locking drops it there.

/// What trying a key gave.
enum PriceKeyResult: Equatable {
    case saved
    /// Nothing was saved, and why in plain words.
    case failed(String)
}

extension Store {
    /// A symbol every account can ask for, to try a key with.
    static let priceTestSymbol = "AAPL.US"

    var hasPriceKey: Bool { data.priceKey != nil }
    var isRefreshing: Bool { priceRun != nil }

    private static func refusal(_ code: MarketFailure.Code, _ message: String) -> MarketFailure {
        var failure = MarketFailure(code)
        failure.message = message
        return failure
    }

    private static var noCalls: MarketFailure { refusal(.limit, "No price requests are left today.") }
    private static var notNow: MarketFailure { refusal(.refused, "Prices are not available now.") }

    // MARK: Key

    /// Tries the key with one request, and keeps it only when that worked.
    func connectPrices(_ typed: String) async -> PriceKeyResult {
        let key = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard phase == .open, !isDemo, !key.isEmpty else { return .failed(Self.notNow.message) }
        guard data.priceCallsLeft() > 0 else { return .failed(Self.noCalls.message) }
        let started = session
        guard keepPrices({ $0.countPriceCall(search: true) }) else { return .failed("The key was not tried.") }
        priceKeyTry += 1
        let attempt = priceKeyTry
        let reply = await market.closes(key: key, symbol: Self.priceTestSymbol)
        guard session == started, phase == .open else { return .failed("The app was locked, so nothing was saved.") }
        // The service's limit holds for the day, even when this try no longer counts.
        if reply.failure?.code == .limit {
            _ = keepPrices { $0.applyPrices(.limitReached, for: Self.priceTestSymbol); return true }
        }
        guard priceKeyTry == attempt else { return .failed("This key was not saved.") }
        if let code = reply.failure?.code {
            return .failed("\(MarketFailure(code).message) The key was not saved.")
        }
        guard reply.value != nil, keepPrices({ try $0.setPriceKey(key); return true }) else {
            return .failed("The key was not saved.")
        }
        priceMessage = nil
        refreshPricesIfDue()
        return .saved
    }

    /// Deletes the key. Prices and records stay. Saved twice, so that the backup does not hold it either.
    @discardableResult
    func stopPrices() -> Bool {
        guard phase == .open, !isDemo else { return false }
        priceKeyTry += 1
        forgetPrices()
        let remove = { (d: inout VaultData) -> Bool in try d.setPriceKey(nil); return true }
        return keepPrices(remove) && keepPrices(remove)
    }

    // MARK: Refresh

    /// On the owner's request.
    func refreshPrices() { startPriceRefresh(manual: true) }

    /// After unlocking and on coming to the front.
    func refreshPricesIfDue() { startPriceRefresh(manual: false) }

    private func startPriceRefresh(manual: Bool) {
        guard phase == .open, !isDemo, priceRun == nil, let key = data.priceKey else { return }
        // A run that failed is not tried again at every switch to the app, which would use up the day.
        if !manual {
            guard data.priceRefreshIsDue(),
                  lastPriceRun.map({ Date.now.timeIntervalSince($0) > 3600 }) ?? true else { return }
        }
        let symbols = data.priceRequests()
        guard !symbols.isEmpty else {
            if manual { priceMessage = data.priceCallsLeft() == 0 ? Self.noCalls.message : "There are no prices to fetch now." }
            return
        }
        lastPriceRun = .now
        priceMessage = nil
        let run = UUID()
        priceRun = run
        let task = Task { await fetchPrices(symbols, key: key, run: run) }
        priceCancel = { task.cancel() }
    }

    private func fetchPrices(_ symbols: [String], key: String, run: UUID) async {
        /// Still this run, unlocked, with the same key.
        func goesOn() -> Bool { priceRun == run && phase == .open && !isDemo && data.priceKey == key }
        defer {
            if priceRun == run { priceRun = nil; priceCancel = nil }
        }
        var missed = false
        for symbol in symbols {
            // Counted and saved before asking, so that it counts even when no reply comes back.
            guard goesOn() else { return }
            guard keepPrices({ $0.countPriceCall(search: false) }) else {
                priceMessage = Self.noCalls.message
                return
            }
            let reply = await market.closes(key: key, symbol: symbol)
            guard goesOn() else { return }
            let answer: PriceReply
            switch reply.failure?.code {
            case .wrongKey: answer = .wrongKey
            case .limit: answer = .limitReached
            case .offline:
                priceMessage = reply.failure?.message
                return
            case .some: answer = .failed
            case nil:
                answer = reply.value.map { closes in
                    .closes(closes.compactMap { c in CalendarDay(c.day).map { DayClose(day: $0, close: c.close) } })
                } ?? .failed
            }
            if answer == .failed { missed = true }
            var stop = false
            // Applied to the data as it is now, so that nothing the owner did meanwhile is lost.
            guard keepPrices({ stop = !$0.applyPrices(answer, for: symbol); return true }) else { return }
            if stop {
                priceMessage = reply.failure.map { MarketFailure($0.code).message }
                return
            }
        }
        guard goesOn(), keepPrices({ $0.finishPriceRefresh(); return true }) else { return }
        priceMessage = missed ? "Some prices could not be fetched." : nil
    }

    // MARK: Search

    /// Matches for a name, code or ISIN, or why there are none.
    func searchPrices(_ text: String) async -> Result<[MarketMatch], MarketFailure> {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard phase == .open, !isDemo, !text.isEmpty, let key = data.priceKey else { return .failure(Self.notNow) }
        guard data.priceCallsLeft() > 0 else { return .failure(Self.noCalls) }
        let started = session
        guard keepPrices({ $0.countPriceCall(search: true) }) else { return .failure(Self.notNow) }
        let reply = await market.search(key: key, text: text)
        guard session == started, phase == .open else { return .failure(Self.notNow) }
        if let code = reply.failure?.code {
            if code == .limit { _ = keepPrices { $0.applyPrices(.limitReached, for: ""); return true } }
            return .failure(Self.refusal(code, reply.failure?.message ?? MarketFailure(code).message))
        }
        return reply.value.map { .success($0) } ?? .failure(MarketFailure(.unreadable))
    }

    /// Searches for a holding's ISIN, once only. When it is not found, the owner types the prices.
    func lookUpISIN(_ holding: Holding) async -> Result<[MarketMatch], MarketFailure> {
        guard phase == .open, !isDemo, hasPriceKey else { return .failure(Self.notNow) }
        guard let isin = data.holdingRecord(holding).isin, !isin.isEmpty else {
            return .failure(Self.refusal(.badRequest, "This holding has no ISIN."))
        }
        let typeThem = Self.refusal(.notFound, "EODHD does not have this ISIN. Type its prices yourself.")
        guard !data.isinWasTried(holding.id) else { return .failure(typeThem) }
        guard data.priceCallsLeft() > 0 else { return .failure(Self.noCalls) }
        let started = session
        guard keepPrices({ $0.setISINTried(holding.id, true) }) else { return .failure(Self.notNow) }
        let result = await searchPrices(isin)
        guard session == started, phase == .open else { return .failure(Self.notNow) }
        switch result {
        case .success(let matches):
            return matches.isEmpty ? .failure(typeThem) : .success(matches)
        case .failure(let failure):
            if failure.code == .notFound { return .failure(typeThem) }
            // No answer about the ISIN, so it may be tried again.
            _ = keepPrices { $0.setISINTried(holding.id, false) }
            return .failure(failure)
        }
    }
}
