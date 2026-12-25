import Foundation
import MoneyCore

/// Investments, with invented holdings and prices and a fixed calendar.
func investmentsChecks(_ check: (String, Bool) -> Void) {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Europe/Lisbon")!
    func day(_ text: String) -> CalendarDay { CalendarDay(text)! }
    func moment(_ text: String, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        let p = day(text).parts
        return cal.date(from: DateComponents(year: p.year, month: p.month, day: p.day, hour: hour, minute: minute))!
    }
    func number(_ text: String) -> Decimal { Decimal(string: text)! }
    func closes(_ list: [(String, String)]) -> PriceReply { .closes(list.map { DayClose(day: day($0.0), close: number($0.1)) }) }
    let now = moment("2027-04-10")
    func add(_ d: inout VaultData, _ name: String, symbol: String? = nil, currency: String? = nil) -> UUID {
        d.addHolding(name: name, symbol: symbol, currency: currency, now: now)!
    }
    @discardableResult
    func buy(_ d: inout VaultData, _ id: UUID, _ on: String, _ cents: Int, _ units: String? = nil, fees: Int = 0) -> UUID? {
        d.addPurchase(id, day: day(on), euroCents: cents, feesCents: fees, units: units.map(number), now: now, calendar: cal)
    }
    @discardableResult
    func sell(_ d: inout VaultData, _ id: UUID, _ on: String, _ cents: Int, _ units: String) -> UUID? {
        d.addSale(id, day: day(on), euroCents: cents, units: number(units), now: now, calendar: cal)
    }
    func fetch(_ d: inout VaultData, _ symbol: String, _ list: [(String, String)]) {
        d.applyPrices(closes(list), for: symbol, now: now, calendar: cal)
    }
    func summary(_ d: VaultData, _ at: Date? = nil) -> InvestmentSummary { d.investmentSummary(now: at ?? now, calendar: cal) }
    func holding(_ d: VaultData, _ id: UUID) -> Holding { d.holdings.first { $0.id == id }! }
    func trip(_ d: VaultData) -> VaultData? { try? JSONDecoder().decode(VaultData.self, from: JSONEncoder().encode(d)) }

    // An older vault first: holdings and no section.
    let old = """
    {"version":1,"accounts":[],"transactions":[],"categories":[],"rules":[],"goals":[],"ignoredSubscriptions":[],
     "holdings":[{"id":"00000000-0000-0000-0000-0000000000F1","name":"Invented fund","quantity":9.4,"costCents":98000,"valueCents":112640,"updated":800000000}]}
    """
    let opened = try? JSONDecoder().decode(VaultData.self, from: Data(old.utf8))
    check("an older vault's holding is one purchase with the date missing, and keeps its value", opened.map { d in
        let p = summary(d).positions.first
        return d.holdings.map(\.quantity) == [9.4] && d.investedCents == 112_640 && d.sections.isEmpty
            && p?.units == number("9.4") && p?.costCents == 98_000 && p?.valueCents == 112_640 && p?.dateMissing == true
            && p?.openGainCents == 14_640 && summary(d).yearlyRate == nil && d.investmentHistory(.all, now: now, calendar: cal).isEmpty
            && trip(d)?.holdings == d.holdings
    } ?? false)
    check("adding to an older holding keeps what it had", opened.map { d in
        var d = d
        let id = d.holdings[0].id
        buy(&d, id, "2027-01-04", 10_000, "0.6")
        return holding(d, id).quantity == 10 && holding(d, id).costCents == 108_000 && holding(d, id).valueCents == 122_640
            && d.holdingRecord(holding(d, id)).purchases.count == 2
    } ?? false)
    check("selling half of an unpriced holding halves its typed value", opened.map { d in
        var d = d
        let id = d.holdings[0].id
        sell(&d, id, "2027-01-04", 60_000, "4.7")
        return holding(d, id).valueCents == 56_320 && holding(d, id).costCents == 49_000 && summary(d).realisedCents == 11_000
    } ?? false)

    check("a price leaves the typed value of a holding with no units", opened.map { old in
        var d = old
        d.holdings[0].quantity = 0
        let id = d.holdings[0].id
        let fresh = add(&d, "Invented new")
        d.holdings[1].valueCents = 5_000
        for (i, holdingID) in [id, fresh].enumerated() {
            d.setHoldingIdentity(holdingID, symbol: "NONE\(i).US", exchange: nil, currency: nil, isin: nil, now: now, calendar: cal)
            fetch(&d, "NONE\(i).US", [("2027-04-08", "10"), ("2027-04-10", "11")])
        }
        return d.holdings.map(\.valueCents) == [112_640, 5_000] && summary(d).positions.map(\.valueCents) == [112_640, 5_000]
            && summary(d).changeCents == nil
    } ?? false)

    // Days.
    check("a day is the same text out as in, and only a real one is read",
          day("2028-02-29").adding(1).description == "2028-03-01" && CalendarDay("2027-02-29") == nil && CalendarDay("2027-2-1") == nil
          && day("2027-03-31").monthsBefore(1).description == "2027-02-28" && day("2027-01-15").monthsBefore(3).description == "2026-10-15"
          && CalendarDay(moment("2027-03-28", 0, 30), timeZone: cal.timeZone) == day("2027-03-28"))

    // First in, first out.
    var d = VaultData()
    var id = add(&d, "Invented share")
    buy(&d, id, "2027-01-04", 1_000, "3")
    buy(&d, id, "2027-02-01", 2_000, "2")
    sell(&d, id, "2027-03-01", 500, "1")
    check("a part of the oldest lot takes its rounded share of the cost",
          holding(d, id).costCents == 2_667 && summary(d).realisedCents == 167 && holding(d, id).quantity == 4)
    sell(&d, id, "2027-03-02", 900, "2")
    check("the rest of a lot takes the rest of its cents",
          holding(d, id).costCents == 2_000 && summary(d).realisedCents == 400)
    let before = d
    check("selling more than held is refused, also before it was bought",
          sell(&d, id, "2027-03-03", 1, "2.00000001") == nil && sell(&d, id, "2027-01-01", 1, "1") == nil
          && d.holdings == before.holdings && d.investments == before.investments)
    let first = d.holdingRecord(holding(d, id)).purchases[0].id
    check("a purchase that a sale needs cannot be removed", !d.removeInvestmentEntry(first, of: id, now: now, calendar: cal))
    d.addDividend(id, day: day("2027-03-05"), euroCents: 150, now: now, calendar: cal)
    d.addInvestmentFee(id, day: day("2027-03-06"), euroCents: 40, now: now, calendar: cal)
    check("dividends stand apart and standalone fees reduce the realised gain",
          summary(d).dividendCents == 150 && summary(d).realisedCents == 360
          && summary(d).gainedCents == summary(d).openGainCents + 510)

    // Splits.
    d = VaultData()
    id = add(&d, "Invented split")
    buy(&d, id, "2027-01-04", 10_000, "1.5")
    d.typePrice(100, of: id, day: day("2027-01-05"), now: now, calendar: cal)
    d.addSplit(id, day: day("2027-02-01"), ratio: 2, now: now, calendar: cal)
    buy(&d, id, "2027-02-01", 5_000, "1")
    check("a split multiplies the units held before its day, never the cost", holding(d, id).quantity == 4 && holding(d, id).costCents == 15_000)
    check("an earlier price is divided by the split until a newer one is known", holding(d, id).valueCents == 20_000)

    // Proposed units, weekends and currencies.
    d = VaultData()
    id = add(&d, "Invented dollar share", symbol: "INVT.US", currency: "USD")
    fetch(&d, "EURUSD.FOREX", [("2027-03-05", "1.25")])
    fetch(&d, "INVT.US", [("2027-03-05", "40")])
    check("a weekend purchase proposes units at the last close and rate, to 8 decimals",
          d.proposedUnits(id, day: day("2027-03-07"), euroCents: 10_100, feesCents: 100) == number("3.125")
          && d.proposedUnits(id, day: day("2027-03-12"), euroCents: 10_000) != nil
          && d.proposedUnits(id, day: day("2027-03-13"), euroCents: 10_000) == nil
          && d.proposedUnits(id, day: day("2027-03-04"), euroCents: 10_000) == nil)
    check("a day older than the prices needs the units", buy(&d, id, "2027-03-01", 10_000) == nil)
    let trade = buy(&d, id, "2027-03-07", 10_000)!
    check("proposed units are estimated", summary(d).positions[0].estimated && summary(d).positions[0].units == number("3.125")
          && d.holdingRecord(holding(d, id)).purchases[0].totalCents == 12_500)
    d.setUnits(number("3.1"), trade: trade, of: id, now: now, calendar: cal)
    check("typed units are not", !summary(d).positions[0].estimated && holding(d, id).quantity == 3.1)
    check("value is units at the close, at the rate of its day", holding(d, id).valueCents == 9_920 && d.investedCents == 9_920)
    var pence = VaultData()
    let gbx = add(&pence, "Invented London share", symbol: "INVT.LSE", currency: "GBX")
    fetch(&pence, "EURGBP.FOREX", [("2027-03-04", "0.8")])
    fetch(&pence, "INVT.LSE", [("2027-03-05", "400")])
    buy(&pence, gbx, "2027-03-05", 10_000)
    check("pence are a hundredth of a pound, and a missing rate takes the one before",
          summary(pence).positions[0].units == number("20") && pence.investedCents == 10_000)
    var thirds = VaultData()
    let third = add(&thirds, "Invented third", symbol: "INVT.X")
    fetch(&thirds, "INVT.X", [("2027-03-05", "3")])
    check("units that do not end are cut at 8 decimals", thirds.proposedUnits(third, day: day("2027-03-05"), euroCents: 100) == number("0.33333333"))

    // Exact round trip.
    var coin = VaultData()
    let coinID = add(&coin, "Invented coin")
    buy(&coin, coinID, "2027-01-04", 100, "0.12345678")
    buy(&coin, coinID, "2027-01-05", 100, "21000000.00000001")
    coin.typePrice(number("0.000012345678901234"), of: coinID, day: day("2027-01-06"), now: now, calendar: cal)
    let back = trip(coin)
    check("units and prices survive the file to the last digit", back?.investments == coin.investments
          && back?.holdingRecord(holding(coin, coinID)).purchases.map(\.units) == [number("0.12345678"), number("21000000.00000001")]
          && back?.unitPrice(coinID, on: day("2027-01-06"))?.price == number("0.000012345678901234"))

    // Typed prices and their age.
    check("a typed price gives the value and is marked so", coin.unitPrice(coinID, on: day("2027-01-07"))?.source == .typed
          && PriceSource.market.rawValue == "EODHD" && coin.unitPrice(coinID, on: day("2027-01-05")) == nil)
    let price = coin.unitPrice(coinID, on: day("2027-04-10"))
    check("a price is old after 5 days", price?.isOld(today: day("2027-01-11")) == false && price?.isOld(today: day("2027-01-12")) == true)

    // History, stepped.
    d = VaultData()
    id = add(&d, "Invented fund")
    buy(&d, id, "2027-04-01", 10_000, "2")
    d.typePrice(50, of: id, day: day("2027-04-05"), now: now, calendar: cal)
    d.typePrice(60, of: id, day: day("2027-04-08"), now: now, calendar: cal)
    let points = d.investmentHistory(.all, now: now, calendar: cal)
    check("history starts at the first price and steps between prices",
          points.map(\.valueCents) == [10_000, 10_000, 10_000, 12_000, 12_000, 12_000] && points.first?.day == day("2027-04-05")
          && points.allSatisfy { $0.putInCents == 10_000 && $0.compareCents == nil })
    d.accounts = [Account(name: "Invented account", kind: .current, openingCents: 500)]
    d.transactions = [Transaction(accountID: d.accounts[0].id, date: moment("2027-03-10"), text: "INVENTED", cents: 100)]
    check("net worth history has the investments from their first price",
          d.netWorthHistory(months: nil, now: now).map(\.cents) == [600, 12_600])
    var long = VaultData()
    let longID = add(&long, "Invented long")
    buy(&long, longID, "2025-01-01", 100, "1")
    long.typePrice(1, of: longID, day: day("2025-01-01"), now: now, calendar: cal)
    check("1, 3 and 12 months begin that far back",
          [InvestmentRange.month, .quarter, .year].map { long.investmentHistory($0, now: now, calendar: cal).first?.day.description }
          == ["2027-03-10", "2027-01-10", "2026-04-10"])

    // Change since yesterday.
    d = VaultData()
    id = add(&d, "Invented mover")
    buy(&d, id, "2027-04-01", 10_000, "1")
    d.typePrice(100, of: id, day: day("2027-04-09"), now: now, calendar: cal)
    d.typePrice(110, of: id, day: day("2027-04-10"), now: now, calendar: cal)
    buy(&d, id, "2027-04-10", 11_000, "1")
    check("the change since yesterday leaves out money put in today",
          summary(d).changeCents == 1_000 && summary(d).changeRate == 1_000.0 / 21_000.0)
    sell(&d, id, "2027-04-10", 22_000, "2")
    check("and money taken out today", summary(d).changeCents == 1_000 + 0 && summary(d).valueCents == 0)

    // Yearly rate and shares.
    d = VaultData()
    id = add(&d, "Invented year")
    buy(&d, id, "2026-04-10", 100_000, "1")
    d.typePrice(1_100, of: id, day: day("2027-04-09"), now: now, calendar: cal)
    check("ten percent in a year is a yearly rate of ten percent", summary(d).yearlyRate.map { abs($0 - 0.1) < 1e-9 } ?? false)
    check("no rate under 90 days",
          summary(d, moment("2026-07-08")).yearlyRate == nil && summary(d, moment("2027-04-09")).yearlyRate != nil)
    let other = add(&d, "Invented quarter")
    buy(&d, other, "2027-04-01", 36_000, "1")
    d.typePrice(Decimal(string: "366.66")!, of: other, day: day("2027-04-09"), now: now, calendar: cal)
    check("each holding's share of the whole", summary(d).positions.map(\.share) == [110_000.0 / 146_666.0, 36_666.0 / 146_666.0])

    // Compare with.
    d = VaultData()
    id = add(&d, "Invented own")
    buy(&d, id, "2027-01-04", 10_000, "1")
    buy(&d, id, "2027-02-01", 10_000, "1")
    d.setCompareFund("INDEX.X")
    fetch(&d, "INDEX.X", [("2027-02-01", "100")])
    check("no comparison when the fund's prices do not reach back", d.comparisonCents(now: now, calendar: cal) == nil)
    fetch(&d, "INDEX.X", [("2027-01-04", "80"), ("2027-03-01", "110"), ("2027-04-09", "120")])
    check("the same euros on the same days buy the fund", d.comparisonCents(now: now, calendar: cal) == 27_000)
    sell(&d, id, "2027-03-01", 11_000, "1")
    check("and sales sell it", d.comparisonCents(now: now, calendar: cal) == 15_000)

    // Refresh.
    check("due after the latest 23:00, or never done",
          PriceRules.isDue(last: nil, now: now, calendar: cal)
          && PriceRules.isDue(last: moment("2027-04-09", 22, 59), now: now, calendar: cal)
          && !PriceRules.isDue(last: moment("2027-04-09", 23, 0), now: now, calendar: cal)
          && PriceRules.isDue(last: moment("2027-04-10", 12), now: moment("2027-04-10", 23, 0), calendar: cal))
    d = VaultData()
    for i in 0..<20 { _ = add(&d, "Invented \(i)", symbol: "S\(i).US", currency: "USD") }
    d.setCompareFund("INDEX.LSE", currency: "GBX")
    fetch(&d, "S0.US", [("2027-04-08", "10")])
    fetch(&d, "S1.US", [("2027-04-07", "10")])
    let asked = d.priceRequests(now: now)
    check("17 requests: each currency once, then never priced first", asked.count == 17
          && asked.prefix(3) == ["EURUSD.FOREX", "EURGBP.FOREX", "S2.US"])
    var few = VaultData()
    for i in 0..<2 { _ = add(&few, "Invented \(i)", symbol: "S\(i).US") }
    fetch(&few, "S0.US", [("2027-04-08", "10")])
    fetch(&few, "S1.US", [("2027-04-07", "10")])
    check("the oldest newest price goes first", few.priceRequests(now: now) == ["S1.US", "S0.US"])
    var counted = 0
    while d.countPriceCall(search: false, now: now) { counted += 1 }
    check("a refresh counts 17 at most and leaves 3 for searches",
          counted == 17 && d.priceCallsLeft(now: now) == 3 && d.priceRequests(now: now).isEmpty)
    var searches = 0
    while d.countPriceCall(search: true, now: now) { searches += 1 }
    check("20 a day, and a new day at midnight GMT", searches == 3 && d.priceCallsLeft(now: now) == 0
          && d.priceCallsLeft(now: moment("2027-04-11", 0, 30)) == 0 && d.priceCallsLeft(now: moment("2027-04-11", 1)) == 20)
    check("a wrong key and the limit stop the run, a failure does not",
          few.applyPrices(.failed, for: "S0.US", now: now) && !few.applyPrices(.wrongKey, for: "S0.US", now: now)
          && !few.applyPrices(.limitReached, for: "S0.US", now: now) && few.priceCallsLeft(now: now) == 0)
    few.finishPriceRefresh(now: now)
    check("a finished refresh is not due again that day", !few.priceRefreshIsDue(now: now, calendar: cal))

    // A restored copy.
    func counting(_ calls: Int, on: String) -> VaultData {
        var d = VaultData()
        for _ in 0..<calls { d.countPriceCall(search: true, now: moment(on)) }
        return d
    }
    func restored(_ copy: VaultData, over current: VaultData, _ on: String) -> Int {
        var copy = copy
        copy.keepPriceCalls(from: current)
        return copy.priceCallsLeft(now: moment(on))
    }
    check("restoring a copy never gives back requests already made",
          restored(counting(2, on: "2027-04-10"), over: counting(9, on: "2027-04-10"), "2027-04-10") == 11
          && restored(counting(9, on: "2027-04-10"), over: counting(2, on: "2027-04-10"), "2027-04-10") == 11
          && restored(counting(9, on: "2027-04-09"), over: counting(2, on: "2027-04-10"), "2027-04-10") == 18
          && restored(counting(2, on: "2027-04-10"), over: counting(9, on: "2027-04-09"), "2027-04-10") == 18
          && restored(VaultData(), over: counting(9, on: "2027-04-10"), "2027-04-10") == 11
          && restored(counting(9, on: "2027-04-10"), over: VaultData(), "2027-04-10") == 11)

    // Split questions.
    d = VaultData()
    id = add(&d, "Invented jumper", symbol: "JUMP.US")
    buy(&d, id, "2027-03-01", 20_000, "2")
    fetch(&d, "JUMP.US", [("2027-03-01", "100"), ("2027-03-02", "140")])
    check("40 percent is taken as it is", d.investments.questions.isEmpty && d.investedCents == 28_000)
    let jump = [("2027-03-02", "140"), ("2027-03-03", "70"), ("2027-03-04", "71")]
    fetch(&d, "JUMP.US", jump)
    check("more than 40 percent applies nothing from that day and asks once", d.investedCents == 28_000
          && d.investments.questions.map(\.day) == [day("2027-03-03")] && d.priceRequests(now: now).isEmpty)
    var real = d
    check("a split answer records the split",
          d.answerSplitQuestion(symbol: "JUMP.US", day: day("2027-03-03"), .split(2), now: now, calendar: cal))
    fetch(&d, "JUMP.US", jump)
    check("and the closes are then taken", d.investments.questions.isEmpty && holding(d, id).quantity == 4
          && holding(d, id).costCents == 20_000 && d.investedCents == 28_400)
    real.answerSplitQuestion(symbol: "JUMP.US", day: day("2027-03-03"), .realMove, now: now, calendar: cal)
    fetch(&real, "JUMP.US", jump)
    check("a real move is accepted and not asked again",
          real.investments.questions.isEmpty && holding(real, id).quantity == 2 && real.investedCents == 14_200)
    var known = VaultData()
    let knownID = add(&known, "Invented known", symbol: "KNOW.US")
    known.addSplit(knownID, day: day("2027-03-03"), ratio: 2, now: now, calendar: cal)
    fetch(&known, "KNOW.US", [("2027-03-02", "140"), ("2027-03-03", "70")])
    check("a split already on record is not asked about", known.investments.questions.isEmpty)
    fetch(&known, "KNOW.US", [("2026-03-02", "150")])
    check("one close per day is kept, older ones too", known.investments.closes["KNOW.US"]?.count == 3)

    check("a holding's prices come oldest first", d.priceHistory(id).map(\.day.description)
          == ["2027-03-01", "2027-03-02", "2027-03-03", "2027-03-04"])
    let kept = holding(d, id)
    check("renaming changes only the name, and never to nothing",
          !d.renameHolding(id, to: "  ") && d.renameHolding(id, to: " Invented other ")
          && holding(d, id).name == "Invented other" && holding(d, id).quantity == kept.quantity
          && d.holdingRecord(holding(d, id)).symbol == "JUMP.US")

    d.removeHolding(id)
    check("removing a holding takes its record", d.holdings.isEmpty && d.investments.records.isEmpty)
}
