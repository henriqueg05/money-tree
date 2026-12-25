import CryptoKit
import Foundation
import MarketShared
import MoneyCore

/// The price helper's own checks, asked over XPC as the bank helper's are. Only `selfCheck` is
/// called: `search` and `closes` would send the key and a request to EODHD. Everything else here
/// uses a stand-in with invented replies.
func priceChecks(_ check: (String, Bool) -> Void) {
    MainActor.assumeIsolated { priceKeyChecks(check) }
    helperCheck(check)
}

/// Stands in for the helper. All replies invented.
private final class FakeMarket: PriceLinking, @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [(key: String, asked: String)] = []
    var failure: MarketFailure.Code?
    var matches: [MarketMatch] = []
    /// Keeps a request waiting until it is cancelled, then answers anyway.
    var holds = false
    var onRequest: (@MainActor () -> Void)?
    /// Runs before the answer to the next request only.
    var during: (@MainActor () async -> Void)?

    var asked: [String] { lock.withLock { seen.map(\.asked) } }
    var keys: Set<String> { lock.withLock { Set(seen.map(\.key)) } }
    func forget() { lock.withLock { seen = [] } }

    private func note(_ key: String, _ asked: String) async {
        lock.withLock { seen.append((key, asked)) }
        await MainActor.run { onRequest?() }
        let once = during
        during = nil
        await once?()
        if holds { try? await Task.sleep(nanoseconds: 10_000_000_000) }
    }

    func search(key: String, text: String) async -> MarketReply<[MarketMatch]> {
        await note(key, text)
        if let failure { return MarketReply(failure: MarketFailure(failure)) }
        return MarketReply(value: matches)
    }

    func closes(key: String, symbol: String) async -> MarketReply<[MarketClose]> {
        await note(key, symbol)
        if let failure { return MarketReply(failure: MarketFailure(failure)) }
        return MarketReply(value: [MarketClose(day: "2026-12-18", close: 10)])
    }
}

private struct NoBank: BankLinking {}

private let secret = "SECRET-PRICE-KEY"

@MainActor private func pump(_ seconds: Double = 5, until done: () -> Bool) {
    let end = Date.now.addingTimeInterval(seconds)
    while !done(), Date.now < end { RunLoop.main.run(until: Date.now.addingTimeInterval(0.01)) }
}

@MainActor private func wait<T: Sendable>(_ work: @escaping @MainActor () async -> T) -> T? {
    var result: T?
    Task { result = await work() }
    pump { result != nil }
    return result
}

/// An open app over a vault of its own in a temporary folder.
@MainActor private struct Bench {
    let folder: URL
    let vault: Vault
    let key = SymmetricKey(size: .bits256)
    let market = FakeMarket()
    let store: Store

    init(_ dir: URL, _ name: String, priceKey: String?, symbols: [String] = ["AAA.US", "BBB.US"]) throws {
        folder = dir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        vault = Vault(url: folder.appendingPathComponent("t.vault"), service: TestRun.name("prices-\(name)"))
        var data = VaultData.starter()
        let account = Account(name: "A", kind: .current)
        data.accounts = [account]
        data.merge([Transaction(accountID: account.id, date: .now, text: "INVENTED ROW", cents: -100)])
        for symbol in symbols {
            if let id = data.addHolding(name: "Invented \(symbol)", symbol: symbol, currency: "USD", isin: "XX0000000001") {
                data.addPurchase(id, day: CalendarDay(2026, 12, 1), euroCents: 12_345, units: 7)
            }
        }
        if let priceKey { try data.setPriceKey(priceKey) }
        try vault.save(data, key)
        store = Store(bank: NoBank(), defaults: UserDefaults(suiteName: TestRun.name("prices"))!, vault: vault, market: market)
    }

    func open() {
        store.recover(Vault.text(for: key))
        pump(0.3) { false }
        settle()
    }

    func settle() { pump { !store.isRefreshing && !store.bankBusy } }

    var saved: VaultData? { try? vault.load(key) }
    var backup: VaultData? { try? Vault(url: vault.backupURL, service: vault.service).load(key) }

    func remove() {
        store.lock()
        vault.deleteKey()
        try? FileManager.default.removeItem(at: folder)
    }
}

@MainActor private func priceKeyChecks(_ check: (String, Bool) -> Void) {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
        try? FileManager.default.removeItem(at: dir)
        TestRun.removeSettings("prices")
    }
    do {
        let plain = try Bench(dir, "old", priceKey: nil)
        defer { plain.remove() }
        plain.open()
        check("prices: a vault without a key opens and asks for nothing",
              plain.store.phase == .open && !plain.store.hasPriceKey && plain.market.asked.isEmpty
              && plain.store.data.transactions.count == 1)
        plain.market.failure = .wrongKey
        let refused = wait { await plain.store.connectPrices(secret) }
        check("prices: a wrong key is not saved, and is not in the message",
              refused == .failed("\(MarketFailure(.wrongKey).message) The key was not saved.") && !plain.store.hasPriceKey)
        plain.market.failure = nil
        plain.market.forget()
        let connected = wait { await plain.store.connectPrices("  \(secret)\n") }
        plain.settle()
        check("prices: a key that works is saved and the prices are fetched",
              connected == .saved && plain.saved?.priceKey == secret && plain.store.data.investments.lastRefresh != nil
              && plain.market.asked == ["AAPL.US", "EURUSD.FOREX", "AAA.US", "BBB.US"])

        let run = try Bench(dir, "run", priceKey: secret)
        defer { run.remove() }
        run.market.onRequest = { [store = run.store] in
            if store.data.goals.isEmpty { store.change { $0.goals = [Goal(name: "Invented", targetCents: 100, savedCents: 0, due: .now)] } }
        }
        run.open()
        check("prices: unlocking fetches, sending only the key and one symbol at a time",
              run.market.asked == ["EURUSD.FOREX", "AAA.US", "BBB.US"] && run.market.keys == [secret])
        check("prices: the answers are saved, and a change made meanwhile is kept",
              run.saved?.investments.closes["AAA.US"]?.count == 1 && run.saved?.investments.lastRefresh != nil
              && run.saved?.goals.count == 1 && run.store.data.priceCallsLeft() == 17)
        run.market.forget()
        run.store.refreshPricesIfDue()
        run.settle()
        check("prices: nothing is asked again before it is due", run.market.asked.isEmpty)

        let data = run.store.data
        var text = ["\(data)", String(reflecting: data), "\(data.sections)",
                    "\(String(describing: data.sections.raw(for: PriceKey.section)))",
                    "\(PriceKey(key: secret))", run.store.priceMessage ?? "", run.store.problem ?? ""].joined(separator: "\n")
        dump(data, to: &text); dump(data.sections, to: &text); dump(PriceKey(key: secret), to: &text)
        check("prices: printing or dumping never shows the key", !text.contains(secret))
        let copy = run.store.makeCopy().flatMap { try? Vault.openCopy($0, recoveryKey: Vault.text(for: run.key)).0 }
        check("prices: the key is in neither the CSV export nor an encrypted copy",
              !run.store.exportCSV().contains(secret) && copy?.transactions.count == 1
              && copy?.sections.contains(PriceKey.section) == false)
        if var other = copy {
            try other.setPriceKey("from-the-copy")
            run.store.restoreCopy(other, key: run.key) { _ in }
        }
        check("prices: restoring a copy keeps this vault's key", run.saved?.priceKey == secret)

        run.store.change { $0.transactions = [] }
        let closes = run.store.data.investments.closes
        let records = run.store.data.investments.records
        let stopped = run.store.stopPrices()
        check("prices: stopping deletes the key, also from the backup, and keeps prices and records",
              stopped && run.saved?.priceKey == nil && run.backup != nil && run.backup?.priceKey == nil
              && run.saved?.investments.closes == closes && run.saved?.investments.records == records)
        run.store.undo()
        check("prices: undo does not bring the key back", run.store.data.transactions.count == 1 && !run.store.hasPriceKey)

        let many = try Bench(dir, "many", priceKey: secret, symbols: (1...25).map { "S\($0).US" })
        defer { many.remove() }
        many.open()
        check("prices: a refresh stops at 17 requests", many.market.asked.count == 17 && many.store.data.priceCallsLeft() == 3)
        many.market.forget()
        for _ in 0..<4 { _ = wait { await many.store.searchPrices("invented") } }
        many.store.refreshPrices()
        many.settle()
        check("prices: searches have what is left of the 20, and then nothing is asked",
              many.market.asked.count == 3 && many.store.data.priceCallsLeft() == 0)

        for (name, code, left) in [("wrong", MarketFailure.Code.wrongKey, 19), ("limit", .limit, 0), ("offline", .offline, 19)] {
            let stop = try Bench(dir, name, priceKey: secret)
            defer { stop.remove() }
            stop.market.failure = code
            stop.open()
            stop.store.refreshPricesIfDue()
            stop.settle()
            check("prices: a \(name) reply stops the run at once",
                  stop.market.asked.count == 1 && stop.store.data.investments.lastRefresh == nil
                  && stop.store.data.priceCallsLeft() == left && stop.store.priceMessage == MarketFailure(code).message)
        }

        let locked = try Bench(dir, "lock", priceKey: secret)
        defer { locked.remove() }
        locked.market.holds = true
        locked.store.recover(Vault.text(for: locked.key))
        pump { !locked.market.asked.isEmpty }
        locked.store.lock()
        pump(0.5) { false }
        check("prices: locking stops the run and nothing more is kept",
              locked.market.asked.count == 1 && locked.saved?.investments.closes.isEmpty == true
              && locked.saved?.investments.lastRefresh == nil && !locked.store.isRefreshing)

        let isin = try Bench(dir, "isin", priceKey: secret, symbols: [""])
        defer { isin.remove() }
        isin.open()
        isin.market.forget()
        if let holding = isin.store.data.holdings.first {
            isin.market.failure = .offline
            _ = wait { await isin.store.lookUpISIN(holding) }
            isin.market.failure = nil
            _ = wait { await isin.store.lookUpISIN(holding) }
            _ = wait { await isin.store.lookUpISIN(holding) }
        }
        check("prices: an ISIN is looked up once, and again only when there was no answer",
              isin.market.asked == ["XX0000000001", "XX0000000001"])

        let closed = try Bench(dir, "closed", priceKey: nil)
        defer { closed.remove() }
        closed.open()
        closed.market.during = { [store = closed.store] in _ = store.stopPrices() }
        let dropped = wait { await closed.store.connectPrices(secret) }
        check("prices: stopping while a key is tried leaves it unsaved",
              closed.market.asked == ["AAPL.US"] && dropped != nil && dropped != .saved && closed.saved?.priceKey == nil)
        closed.market.during = { [store = closed.store] in _ = await store.connectPrices("NEWER-KEY") }
        let older = wait { await closed.store.connectPrices(secret) }
        closed.settle()
        check("prices: a newer key being tried replaces the older one",
              older != nil && older != .saved && closed.saved?.priceKey == "NEWER-KEY")

        let demo = try Bench(dir, "demo", priceKey: nil)
        defer { demo.remove() }
        demo.store.openDemo()
        _ = wait { await demo.store.connectPrices(secret) }
        demo.store.refreshPrices()
        check("prices: the demo asks for nothing", demo.market.asked.isEmpty && !demo.store.isRefreshing)
    } catch { check("prices: \(error.localizedDescription)", false) }
}

private func helperCheck(_ check: (String, Bool) -> Void) {
    final class Answer: @unchecked Sendable { var lines: [MarketCheckLine] = []; var problem: String? }
    let answer = Answer(), done = DispatchSemaphore(value: 0)
    Task.detached {
        let reply = await askForChecks(patience: 90)
        answer.lines = reply.lines
        answer.problem = reply.problem
        done.signal()
    }
    guard done.wait(timeout: .now() + 100) == .success else {
        return check("market helper: no reply", false)
    }
    if let problem = answer.problem {
        return check("market helper: \(problem)", false)
    }
    check("market helper: sent its checks", !answer.lines.isEmpty)
    for line in answer.lines { check("market helper: \(line.name)", line.ok) }
}

/// Resumes once, whichever of the reply, an error or the timeout comes first.
private final class ReplyOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<(Data?, String?), Never>?
    private var finished = false

    func start(_ waiting: CheckedContinuation<(Data?, String?), Never>) {
        lock.withLock { continuation = waiting }
    }

    func finish(_ data: Data?, _ problem: String?) {
        let waiting: CheckedContinuation<(Data?, String?), Never>? = lock.withLock {
            guard !finished else { return nil }
            finished = true
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(returning: (data, problem))
    }
}

/// One call to the market helper's self-check. Returns its lines, or why there are none.
private func askForChecks(patience: TimeInterval) async -> (lines: [MarketCheckLine], problem: String?) {
    let connection = NSXPCConnection(serviceName: MarketNames.service)
    connection.remoteObjectInterface = NSXPCInterface(with: MarketHelperProtocol.self)
    defer { connection.invalidate() }
    let once = ReplyOnce()
    let reply: (Data?, String?) = await withCheckedContinuation { continuation in
        once.start(continuation)
        connection.interruptionHandler = { once.finish(nil, "the helper was interrupted") }
        connection.invalidationHandler = { once.finish(nil, "the connection to the helper closed") }
        connection.resume()
        let proxy = connection.remoteObjectProxyWithErrorHandler { error in
            once.finish(nil, "XPC error \((error as NSError).code)")
        }
        guard let helper = proxy as? MarketHelperProtocol else {
            return once.finish(nil, "no connection to the helper")
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + patience) {
            once.finish(nil, "the helper did not answer in time")
        }
        helper.selfCheck { data in once.finish(data, nil) }
    }
    guard let data = reply.0 else { return ([], reply.1 ?? "no reply from the helper") }
    guard let decoded = try? JSONDecoder().decode(MarketReply<[MarketCheckLine]>.self, from: data) else {
        return ([], "the helper's reply could not be read")
    }
    if let failure = decoded.failure { return ([], failure.message) }
    return (decoded.value ?? [], nil)
}
