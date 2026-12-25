import Foundation
import MoneyCore

/// Reading a Revolut trading statement, with invented rows and a fixed calendar.
func revolutChecks(_ check: (String, Bool) -> Void) {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Europe/Lisbon")!
    let now = cal.date(from: DateComponents(year: 2027, month: 4, day: 10, hour: 12))!
    func day(_ text: String) -> CalendarDay { CalendarDay(text)! }
    func number(_ text: String) -> Decimal { Decimal(string: text)! }
    let head = "Date,Ticker,Type,Quantity,Price per share,Total Amount,Currency,FX Rate"
    func file(_ rows: [String], _ header: String? = nil) -> RevolutStatement {
        RevolutStatement(Data(([header ?? head] + rows).joined(separator: "\n").utf8))!
    }
    func take(_ d: inout VaultData, _ s: RevolutStatement) -> RevolutImport { d.importRevolut(s, now: now, calendar: cal) }
    func holding(_ d: VaultData, _ name: String) -> Holding? { d.holdings.first { $0.name == name } }
    func record(_ d: VaultData, _ name: String) -> HoldingRecord {
        holding(d, name).map { d.holdingRecord($0) } ?? HoldingRecord()
    }
    func reasons(_ r: RevolutImport) -> [RevolutImport.Problem.Reason] { r.problems.map(\.reason) }

    let rows = [
        "2027-01-02T09:00:00.000000Z,,CASH TOP-UP,,,\"$2,000.00\",USD,1.25",
        "2027-01-04T14:30:00.123456Z,ACME,BUY - MARKET,10,$123.456,\"$1,234.56\",USD,1.25",
        "2027-02-01T10:00:00Z,ACME,SELL - LIMIT,4,USD 150,USD 600.00,USD,1.20",
        "2027-02-15T10:00:00Z,ACME,DIVIDEND,,,USD 12.30,USD,1.23",
        "2027-02-16T10:00:00Z,ACME,CUSTODY FEE,,,-3,USD,1.20",
        "2027-02-17T10:00:00Z,,CASH WITHDRAWAL,,,-10,USD,1.20",
        "2027-02-18T10:00:00Z,ACME,SPINOFF,1,,0,USD,1.20",
        "2027-03-01T10:00:00Z,ZETA,BUY - MARKET,0.12345678,€80,€10.00,EUR,1.00",
    ]
    var d = VaultData()
    let preview = d.previewRevolut(file(rows), now: now, calendar: cal)
    check("a preview changes nothing", d.holdings.isEmpty && d.sections.isEmpty)
    let done = take(&d, file(rows))
    check("the preview is what the import then does", preview == done)
    check("each kind is added, cash moves are ignored and other kinds listed",
          done.count(.purchase) == 2 && done.count(.sale) == 1 && done.count(.dividend) == 1 && done.count(.fee) == 1
          && done.ignored == 2 && done.unknownKinds == ["SPINOFF": 1] && done.problems.isEmpty && done.newHoldings == 2)
    check("euros are the total over the rate, to the cent",
          done.items.map(\.euroCents) == [98_765, 50_000, 1_000, 250, 1_000])
    let acme = record(d, "ACME")
    check("a new holding has the ticker, the row's currency and totals in it",
          acme.currency == "USD" && acme.purchases.map(\.totalCents) == [123_456] && acme.sales.map(\.totalCents) == [60_000]
          && acme.dividends.map(\.euroCents) == [1_000] && acme.fees.map(\.euroCents) == [250]
          && holding(d, "ACME")?.quantity == 6 && holding(d, "ACME")?.costCents == 59_259
          && record(d, "ZETA").purchases.map(\.units) == [number("0.12345678")] && record(d, "ZETA").currency == nil)

    let once = d
    let again = take(&d, file(rows))
    check("the same file a second time adds nothing", again.items.isEmpty && again.duplicates == 5
          && again.newHoldings == 0 && d.holdings == once.holdings && d.investments == once.investments)
    let twin = "2027-03-05T10:00:00Z,ACME,BUY - MARKET,1,$100,$100.00,USD,1.25"
    let later = take(&d, file(rows + [twin, twin]))
    check("a later export adds only the new rows, and two equal rows are both kept",
          later.count(.purchase) == 2 && later.duplicates == 5 && holding(d, "ACME")?.quantity == 8)
    let third = take(&d, file([twin, twin, twin]))
    check("a third equal row is the only one new", third.items.count == 1 && third.duplicates == 2)
    if let id = holding(d, "ACME")?.id, let entry = record(d, "ACME").dividends.first?.id {
        _ = d.removeInvestmentEntry(entry, of: id, now: now, calendar: cal)
    }
    check("a removed entry can be imported again", take(&d, file(rows)).count(.dividend) == 1)

    // Splits.
    var s = VaultData()
    let split = [
        "2027-01-04,ACME,BUY - MARKET,3,,300,EUR,",
        "2027-02-01,ACME,STOCK SPLIT,6,,0,EUR,",
        "2027-02-02,ACME,SELL - MARKET,9,,450,EUR,",
    ]
    let cut = take(&s, file(split))
    check("a split turns the change in units into a ratio, and the cost stays",
          cut.items.map(\.ratio) == [nil, 3, nil] && record(s, "ACME").splits.map(\.ratio) == [3]
          && holding(s, "ACME")?.quantity == 0 && s.investmentSummary(now: now, calendar: cal).realisedCents == 15_000)
    check("a split is not imported twice", take(&s, file(split)).duplicates == 3)
    var t = VaultData()
    _ = take(&t, file([split[0]]))
    let uneven = take(&t, file([split[0], "2027-02-01,ACME,STOCK SPLIT,1,,,EUR,"]))
    check("an uneven ratio still comes to the units held and the same cost",
          uneven.duplicates == 1 && holding(t, "ACME")?.quantity == 4 && holding(t, "ACME")?.costCents == 30_000)
    let near = take(&t, file(["2027-02-03,ACME,STOCK SPLIT,4,,,EUR,"]))
    check("a second split around the same day is not added", reasons(near) == [.splitAlreadyThere] && holding(t, "ACME")?.quantity == 4)
    var u = VaultData()
    check("a split with nothing held is listed and makes no holding",
          reasons(take(&u, file([split[1]]))) == [.nothingToSplit] && u.holdings.isEmpty)

    // All or nothing for a holding.
    var o = VaultData()
    let over = take(&o, file([
        "2027-01-04,ACME,BUY - MARKET,1,,100,EUR,", "2027-01-05,ACME,SELL - MARKET,2,,200,EUR,",
        "2027-01-05,ZETA,BUY - MARKET,1,,100,EUR,",
    ]))
    check("a holding that would sell more than it holds gets nothing; the others do",
          reasons(over) == [.soldMoreThanHeld, .soldMoreThanHeld] && o.holdings.map(\.name) == ["ZETA"] && over.items.count == 1)
    var order = VaultData()
    _ = take(&order, file(["2027-02-01,ACME,SELL - MARKET,1,,200,EUR,", "2027-01-04,ACME,BUY - MARKET,1,,100,EUR,"]))
    check("rows are applied oldest first", holding(order, "ACME")?.quantity == 0 && record(order, "ACME").sales.count == 1)

    // Rows that cannot be read.
    var bad = VaultData()
    let unread = take(&bad, file([
        "05/03/2027,ACME,BUY - MARKET,1,,100,EUR,", "2027-03-05,ACME,BUY - MARKET,x,,100,EUR,",
        "2027-03-05,ACME,BUY - MARKET,1,,\"12,30\",EUR,", "2027-03-05,ACME,BUY - MARKET,1,,100,,",
        "2027-03-05,,CUSTODY FEE,,,-1,EUR,", "2027-03-05,ACME,BUY - MARKET,1,,100,USD,abc",
        "2027-03-05,ACME,BUY - MARKET,1,,100,USD,", "2027-03-05,ACME,DIVIDEND,,,-1,EUR,",
    ]))
    check("an unreadable row is listed and never guessed", bad.holdings.isEmpty && reasons(unread)
          == [.noDate, .noQuantity, .noAmount, .noCurrency, .noTicker, .unreadableRate, .noRate, .notPositive])

    // Without a rate, the book's rate of the day.
    func vault(_ json: String) -> VaultData { try! JSONDecoder().decode(VaultData.self, from: Data(json.utf8)) }
    let start = """
    {"version":1,"accounts":[],"transactions":[],"categories":[],"rules":[],"goals":[],"ignoredSubscriptions":[],
     "holdings":[{"id":"00000000-0000-0000-0000-0000000000F1","name":"acme","quantity":2,"costCents":5000,"valueCents":6000,"updated":800000000},
                 {"id":"00000000-0000-0000-0000-0000000000F2","name":"Other fund","quantity":1,"costCents":900,"valueCents":950,"updated":800000000}],
     "sections":{"investments":{"rates":{"USD":{"2027-03-04":"1.6"}},"records":{},"closes":{},"marketSplits":{},"questions":[],"answered":{}}}}
    """
    var old = vault(start)
    let before = old.holdings
    let rated = take(&old, file(["2027-03-05,ACME,BUY - MARKET,1,,16.00,USD,", "2027-03-20,ACME,BUY - MARKET,1,,16.00,USD,"]))
    check("without a rate the day's rate of the book is used, and an old one is not",
          rated.items.map(\.euroCents) == [1_000] && reasons(rated) == [.noRate])
    check("a holding is matched by name, keeps what it had, and others are untouched",
          old.holdings.count == 2 && old.holdings[1] == before[1] && old.holdings[0].quantity == 3
          && old.holdings[0].costCents == 6_000 && rated.newHoldings == 0
          && record(old, "acme").purchases.first?.source == nil)

    var bySymbol = VaultData()
    let fund = bySymbol.addHolding(name: "Invented index", symbol: "VUAA.XETRA", now: now)!
    let coded = take(&bySymbol, file(["2027-01-04,vuaa,BUY - MARKET,1,,100,EUR,"]))
    check("a holding is matched by the code of its symbol",
          coded.newHoldings == 0 && bySymbol.holdings.map(\.id) == [fund] && bySymbol.holdings[0].quantity == 1)

    // Other column names, chosen by hand.
    var renamed = file(["100,EUR,2027-01-04,ACME,BUY - MARKET,2"], "Value,Money,When,Code,What,How many")
    var none = VaultData()
    check("unknown column names import nothing until chosen",
          !renamed.ready && reasons(take(&none, renamed)) == [.columnsNotChosen] && none.holdings.isEmpty)
    renamed.totalCol = 0; renamed.currencyCol = 1; renamed.dateCol = 2
    renamed.tickerCol = 3; renamed.typeCol = 4; renamed.quantityCol = 5
    check("the chosen columns are read",
          take(&none, renamed).items.count == 1 && holding(none, "ACME")?.costCents == 10_000 && holding(none, "ACME")?.quantity == 2)
    check("column names are matched without case or spaces",
          file([], "date,TICKER,type,quantity,pricepershare,totalamount,currency,fxrate").ready)
    let trip = try? JSONDecoder().decode(VaultData.self, from: JSONEncoder().encode(once))
    var reread = trip ?? VaultData()
    check("what was imported is remembered in the saved file", take(&reread, file(rows)) == again)
}
