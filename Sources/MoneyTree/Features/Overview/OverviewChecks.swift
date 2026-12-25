import Foundation
import MoneyCore

/// The pure views of invented rows: filters, day groups, net worth history and what needs the owner.
func overviewChecks(_ check: (String, Bool) -> Void) {
    func at(_ s: String) -> Date { Statement.date(s)! }
    func day(_ s: String) -> Date { Calendar.current.startOfDay(for: at(s)) }
    let now = at("05-12-2026")

    let current = Account(name: "Invented current", kind: .current, openingCents: 100_000)
    let savings = Account(name: "Invented savings", kind: .savings, openingCents: 50_000)
    let food = MoneyCore.Category("Food", "cart")
    let fun = MoneyCore.Category("Fun", "ticket")
    func row(_ account: Account, _ date: String, _ text: String, _ cents: Int, _ category: MoneyCore.Category? = nil,
             pending: Bool = false) -> Transaction {
        Transaction(accountID: account.id, date: at(date), text: text, cents: cents, categoryID: category?.id, pending: pending)
    }

    // The main invented set: a labelled row, an unlabelled row, two transfers, a pending row, an old pending row.
    let a = row(current, "05-12-2026", "INVENTED SHOP A", -1_000, food)
    var b = row(current, "04-12-2026", "INVENTED CAFE", -500)
    b.note = "Birthday"
    var c = row(current, "01-12-2026", "TRANSFER TO SAVINGS", -20_000)
    c.isTransfer = true
    var dd = row(savings, "01-12-2026", "TRANSFER FROM CURRENT", 20_000)
    dd.isTransfer = true
    let e = row(current, "02-12-2026", "INVENTED PENDING SHOP", -3_000, fun, pending: true)
    let f = row(current, "10-11-2026", "INVENTED PENDING OLD", -700, food, pending: true)

    var d = VaultData()
    d.accounts = [current, savings]
    d.categories = [food, fun]
    d.transactions = [a, b, c, dd, e, f]
    d.renameMerchant(of: "INVENTED SHOP A", to: "Corner Market")

    // MARK: Filters

    let all = d.filtered(RowFilter())
    check("no filter keeps every row, newest first", all.count == 6 && all.first?.id == a.id
          && zip(all, all.dropFirst()).allSatisfy { $0.date >= $1.date })
    check("a filter with nothing set is not active", !RowFilter().isActive)
    var searching = RowFilter()
    searching.search = "shop"
    check("a filter with a search is active", searching.isActive)
    var blank = RowFilter()
    blank.search = "   "
    check("a blank search keeps every row", d.filtered(blank).count == 6)

    var period = RowFilter()
    period.period = DateInterval(start: at("01-12-2026"), end: at("05-12-2026"))
    check("a period includes its start and excludes its end",
          Set(d.filtered(period).map(\.id)) == Set([b.id, c.id, dd.id, e.id]))

    var onSavings = RowFilter()
    onSavings.account = savings.id
    check("an account filter keeps that account's rows", d.filtered(onSavings).map(\.id) == [dd.id])

    var unlabelled = RowFilter()
    unlabelled.label = .none
    check("no label means no category and not a transfer", d.filtered(unlabelled).map(\.id) == [b.id])

    var food0 = RowFilter()
    food0.label = .category(food.id)
    check("a category filter keeps that category", Set(d.filtered(food0).map(\.id)) == Set([a.id, f.id]))

    var pendingOnly = RowFilter()
    pendingOnly.onlyPending = true
    check("pending only keeps pending rows", Set(d.filtered(pendingOnly).map(\.id)) == Set([e.id, f.id]))

    check("a search matches the bank's text", Set(d.filtered(searching).map(\.id)) == Set([a.id, e.id]))
    var noted = RowFilter()
    noted.search = "birthday"
    check("a search matches the note", d.filtered(noted).map(\.id) == [b.id])
    var named = RowFilter()
    named.search = "corner"
    check("a search matches the name shown", d.filtered(named).map(\.id) == [a.id])

    var sized = RowFilter()
    sized.minCents = 500
    sized.maxCents = 1_000
    check("amounts compare their size, both ends included", Set(d.filtered(sized).map(\.id)) == Set([a.id, b.id, f.id]))

    var edges = VaultData()
    edges.accounts = [current]
    edges.transactions = [-499, -500, 1_000, -1_001].map { row(current, "03-12-2026", "INVENTED EDGE", $0) }
    var edgeFilter = RowFilter()
    edgeFilter.minCents = 500
    edgeFilter.maxCents = 1_000
    check("the amount edges: 500 and 1000 in, 499 and 1001 out",
          edges.filtered(edgeFilter).map(\.cents).sorted() == [-500, 1_000])

    // MARK: Totals

    check("transfers are left out of totals", VaultData.total(of: [a, c, dd]) == -1_000 && VaultData.total(of: [c]) == 0)
    check("a total is signed", VaultData.total(of: d.transactions) == -5_200 && VaultData.total(of: []) == 0)

    // MARK: Day groups

    let groups = VaultData.dayGroups(all)
    check("one group per day, newest day first", groups.map(\.day) == [day("05-12-2026"), day("04-12-2026"),
          day("02-12-2026"), day("01-12-2026"), day("10-11-2026")])
    check("a day's total is signed", groups.first?.totalCents == -1_000)
    let december1 = groups.first { $0.day == day("01-12-2026") }
    check("a day's total leaves out transfers", december1?.totalCents == 0 && december1?.rows.count == 2)
    let x = row(current, "05-12-2026", "INVENTED LATER", -2)
    check("rows keep the order given within a day", VaultData.dayGroups([x, a]).first?.rows.map(\.id) == [x.id, a.id]
          && VaultData.dayGroups([a, x]).first?.rows.map(\.id) == [a.id, x.id])
    check("no rows, no days", VaultData.dayGroups([]).isEmpty)

    // MARK: Net worth history

    var hist = VaultData()
    let mine = Account(name: "Invented account", kind: .current, openingCents: 1_000)
    hist.accounts = [mine]
    hist.transactions = [
        row(mine, "20-07-2026", "INVENTED JULY", 100),
        row(mine, "15-09-2026", "INVENTED PAY", 5_000),
        row(mine, "10-10-2026", "INVENTED BILL", -2_000),
        row(mine, "20-11-2026", "INVENTED PENDING", -500, pending: true),
        row(mine, "03-12-2026", "INVENTED SHOP B", -1_000),
        row(mine, "10-12-2026", "INVENTED FUTURE", -7),
    ]
    hist.holdings = [Holding(name: "Invented fund", quantity: 1, costCents: 300_000, valueCents: 400_000)]

    let everything = hist.netWorthHistory(months: nil, now: now)
    check("all months: one point per month end, then now", everything.map(\.cents) == [1_100, 1_100, 6_100, 4_100, 3_600, 2_600])
    check("the month-end points are dated on the last day", everything.map(\.date) == [day("31-07-2026"), day("31-08-2026"),
          day("30-09-2026"), day("31-10-2026"), day("30-11-2026"), now])
    let three = hist.netWorthHistory(months: 3, now: now)
    check("three months: three month ends and now", three.map(\.cents) == [6_100, 4_100, 3_600, 2_600]
          && three.first?.date == day("30-09-2026"))
    let twelve = hist.netWorthHistory(months: 12, now: now)
    check("twelve months never starts before the earliest transaction", twelve.count == 6 && twelve.first?.date == day("31-07-2026"))
    check("zero months is only now", hist.netWorthHistory(months: 0, now: now).map(\.cents) == [2_600])
    check("investments are not in the history", everything.last?.cents == 2_600)
    check("a row after now is not counted", everything.last?.date == now && everything.last?.cents == 2_600)
    var idle = VaultData()
    idle.accounts = [mine]
    check("no transactions, no history", idle.netWorthHistory(months: nil, now: now).isEmpty)
    let short = d.netWorthHistory(months: 3, now: now)
    check("pending rows count, and history starts in the earliest month", short.map(\.cents) == [149_300, 144_800]
          && short.first?.date == day("30-11-2026"))

    check("the chart's nearest point: between, on a tie, past either end, and with none",
          everything.nearest(to: at("20-09-2026"))?.date == day("30-09-2026")
          && [WorthPoint](everything.prefix(2)).nearest(to: day("31-07-2026").addingTimeInterval(
              day("31-08-2026").timeIntervalSince(day("31-07-2026")) / 2))?.date == day("31-07-2026")
          && everything.nearest(to: at("01-01-2020"))?.date == everything.first?.date
          && everything.nearest(to: at("01-01-2030"))?.date == now
          && [WorthPoint]().nearest(to: now) == nil)

    // MARK: What needs you

    check("unlabelled and stale pending are listed", d.needsYou(now: now) == [.unlabelled(count: 1), .stalePending(count: 1)])

    var quiet = d
    quiet.transactions = [a, c, dd, e]
    check("nothing to look at is an empty list", quiet.needsYou(now: now).isEmpty)

    var over = quiet
    over.categories[0].budgetCents = 600
    over.categories[1].budgetCents = 1_000
    check("over budget, biggest excess first", over.needsYou(now: now) == [.overBudget(category: fun.id, overCents: 2_000),
          .overBudget(category: food.id, overCents: 400)])

    let links = [
        BankLink(key: "invented-1", name: "Invented current", accountID: current.id, bankCents: 78_000),
        BankLink(key: "invented-2", name: "Invented savings", accountID: savings.id, bankCents: 70_000),
        BankLink(key: "invented-3", name: "Invented unlinked", accountID: nil, bankCents: 1),
        BankLink(key: "invented-4", name: "Invented gone", accountID: UUID(), bankCents: 5),
        BankLink(key: "invented-5", name: "Invented no balance", accountID: savings.id, bankCents: nil),
    ]
    var mismatch = quiet
    mismatch.bank = BankState(links: links)
    check("a balance that differs from the bank, and the rest skipped",
          mismatch.needsYou(now: now) == [.balanceMismatch(account: current.id, differenceCents: 1_000)])

    var consent = quiet
    consent.bank = BankState(consentEnds: at("08-12-2026"))
    check("consent ending in three days", consent.needsYou(now: now) == [.consent(daysLeft: 3)])
    var ended = quiet
    ended.bank = BankState(consentEnds: at("01-12-2026"))
    check("consent that has ended has no days left", ended.needsYou(now: now) == [.consent(daysLeft: 0)])
    var lasting = quiet
    lasting.bank = BankState(consentEnds: at("20-12-2026"))
    check("consent that lasts is not listed", lasting.needsYou(now: now).isEmpty)

    var rises = VaultData()
    rises.accounts = [current]
    rises.categories = [fun]
    rises.transactions = [
        row(current, "05-09-2026", "INVENTED STREAM", -799, fun),
        row(current, "05-10-2026", "INVENTED STREAM", -799, fun),
        row(current, "05-11-2026", "INVENTED STREAM", -899, fun),
    ]
    rises.renameMerchant(of: "INVENTED STREAM", to: "Invented Streaming")
    check("a price rise, under the name the owner gave", rises.needsYou(now: now)
          == [.priceRise(name: "Invented Streaming", fromCents: 799, toCents: 899)])

    // The limit of four, in the order of the cases.
    var busy = d
    busy.bank = BankState(links: links, consentEnds: at("08-12-2026"))
    busy.categories[0].budgetCents = 600
    busy.categories[1].budgetCents = 1_000
    check("at most four, in order", busy.needsYou(now: now) == [.unlabelled(count: 1), .stalePending(count: 1),
          .balanceMismatch(account: current.id, differenceCents: 500), .consent(daysLeft: 3)])

    // MARK: The screen

    let four = busy.needsYou(now: now)
    check("a copy that is due takes one of the four lines", OverviewNeeds.shown(four, copyDue: true) == Array(four.prefix(3))
          && OverviewNeeds.shown(four, copyDue: false) == four)
    check("stale pending opens the pending rows of all time", OverviewNeeds.action(for: .stalePending(count: 1), now: now)
          == .transactions(month: nil, category: .any, onlyPending: true))
    check("over budget opens that category this month", OverviewNeeds.action(for: .overBudget(category: fun.id, overCents: 1), now: now)
          == .transactions(month: now, category: .one(fun.id), onlyPending: false))
    check("the other lines open their screens",
          [Need.unlabelled(count: 1), .balanceMismatch(account: current.id, differenceCents: 1), .consent(daysLeft: 0),
           .priceRise(name: "Invented", fromCents: 1, toCents: 2)].map { OverviewNeeds.action(for: $0, now: now) }
          == [.screen("Review"), .screen("Accounts"), .screen("Accounts"), .screen("Subscriptions")])

    let won = OverviewNeeds.whereItWent([nil: 300, food.id: 500], results: [fun.id: 200], name: { _ in "" })
    check("a one-result category that won is listed apart", won.bars.map(\.id) == [food.id, nil] && won.results.map(\.cents) == [200])
    let lost = OverviewNeeds.whereItWent([fun.id: 200], results: [fun.id: -200], name: { _ in "" })
    check("a one-result category that lost is listed once", lost.bars.map(\.cents) == [200] && lost.results.isEmpty)

    var both = VaultData()
    both.accounts = [current]
    both.transactions = [row(current, "10-11-2026", "INVENTED OLD UNLABELLED", -100, pending: true)]
    check("a row without a label and pending too long is counted once", Derived(both).needsDecision(now: now) == 1)
    let kept = Derived(busy)
    check("the kept answers are the data's own", kept.needsYou(now: now) == four
          && kept.netWorthHistory(months: 3, now: now) == busy.netWorthHistory(months: 3, now: now)
          && kept.netWorthHistory(months: nil, now: now) == busy.netWorthHistory(months: nil, now: now))

    moneyFlowChecks(check)
}

/// Where the money came from and went: both sides of the drawing add up to the cent.
private func moneyFlowChecks(_ check: (String, Bool) -> Void) {
    func at(_ s: String) -> Date { Statement.date(s)! }
    let account = Account(name: "Invented account", kind: .current, openingCents: 0)
    let pay = MoneyCore.Category("Invented pay", "arrow.down.circle")
    let food = MoneyCore.Category("Invented food", "cart")
    let casino = MoneyCore.Category("Casino", "dice")
    func row(_ date: String, _ cents: Int, _ category: MoneyCore.Category? = nil, transfer: Bool = false) -> Transaction {
        var t = Transaction(accountID: account.id, date: at(date), text: "INVENTED ROW", cents: cents, categoryID: category?.id)
        t.isTransfer = transfer
        return t
    }
    /// Sources and from savings on one side, uses and kept on the other, and the headline figures.
    func balances(_ flow: MoneyFlow, _ income: Int, _ spent: Int) -> Bool {
        let left = flow.sources.reduce(flow.fromSavings) { $0 + $1.cents }
        let right = flow.uses.reduce(flow.kept) { $0 + $1.cents }
        return left == right && left == max(income, spent) && flow.income == income && flow.spent == spent
    }

    var d = VaultData()
    d.accounts = [account]
    d.categories = [pay, food, casino]
    d.transactions = [
        // March: odd cents, a refund, a one-result category that won, and transfers.
        row("01-03-2026", 100_001, pay), row("05-03-2026", -3_333, food), row("06-03-2026", 1_111, food),
        row("07-03-2026", -5_000, casino), row("08-03-2026", 7_003, casino), row("09-03-2026", -7),
        row("10-03-2026", -20_000, transfer: true), row("10-03-2026", 20_000, transfer: true),
        // April: more spent than came in, and the one-result category lost.
        row("01-04-2026", 1_000, pay), row("02-04-2026", -4_999, food),
        row("03-04-2026", -9_001, casino), row("04-04-2026", 2_000, casino),
        // Another year.
        row("15-12-2025", -123, food),
    ]

    let march = d.moneyFlow(month: at("20-03-2026")), marchSides = d.sides(at("20-03-2026"))
    check("a month's flow: both sides equal to the cent, and the headline figures",
          balances(march, marchSides.income, marchSides.spent) && march.income == 103_115 && march.spent == 3_340)
    check("a refund is a source, and a one-result category that won is one source of its net",
          march.sources == [FlowAmount(category: pay.id, cents: 100_001), FlowAmount(category: casino.id, cents: 2_003),
                            FlowAmount(category: food.id, cents: 1_111)]
          && march.uses == [FlowAmount(category: food.id, cents: 3_333), FlowAmount(category: nil, cents: 7)]
          && march.kept == 99_775 && march.fromSavings == 0)
    let april = d.moneyFlow(month: at("01-04-2026")), aprilSides = d.sides(at("01-04-2026"))
    check("spent beyond income comes from savings, and a one-result category that lost is one use of its net",
          balances(april, aprilSides.income, aprilSides.spent) && april.fromSavings == 11_000 && april.kept == 0
          && april.uses == [FlowAmount(category: casino.id, cents: 7_001), FlowAmount(category: food.id, cents: 4_999)])

    let months = d.flowMonths(yearOf: at("01-07-2026"))
    let year = MoneyFlow.sum(months.map(\.flow))
    let sides = months.map { d.sides($0.month) }
    check("a year's flow is its twelve months added, one-result categories netted by month",
          months.count == 12 && balances(year, sides.reduce(0) { $0 + $1.income }, sides.reduce(0) { $0 + $1.spent })
          && year.sources.contains(FlowAmount(category: casino.id, cents: 2_003))
          && year.uses.contains(FlowAmount(category: casino.id, cents: 7_001)))
    check("the twelve months add up to the year's net, and only months with rows are marked",
          months.reduce(0) { $0 + $1.net } == year.income - year.spent
          && months.map(\.hasRows) == (1...12).map { $0 == 3 || $0 == 4 })
    let empty = d.moneyFlow(month: at("01-06-2026"))
    check("an empty month has no bands", empty.sources.isEmpty && empty.uses.isEmpty && empty.total == 0 && balances(empty, 0, 0))
    var moved = VaultData()
    moved.transactions = [row("10-06-2026", -20_000, transfer: true)]
    check("transfers alone make no flow", moved.moneyFlow(month: at("01-06-2026")).total == 0
          && !moved.flowMonths(yearOf: at("01-06-2026")).contains { $0.hasRows })

    var many = VaultData()
    many.categories = (1...9).map { MoneyCore.Category("Invented \($0)", "tag") }
    many.transactions = many.categories.enumerated().map { row("02-05-2026", -(101 + $0.offset * 2), $0.element) }
        + [row("03-05-2026", -101)]
    let flow = many.moneyFlow(month: at("01-05-2026"))
    let banded = MoneyFlow.banded(flow.uses)
    check("seven labels are drawn and the rest are one band, losing nothing",
          banded.shown.count == 7 && banded.smaller.count == 3
          && (banded.shown + banded.smaller).reduce(0) { $0 + $1.cents } == flow.spent
          && banded.shown.map(\.cents) == [117, 115, 113, 111, 109, 107, 105])
    check("equal amounts keep one order, the unlabelled first", banded.smaller.suffix(2).map(\.cents) == [101, 101]
          && banded.smaller.suffix(2).first?.category == nil
          && MoneyFlow.banded(Array(flow.uses.prefix(7))).smaller.isEmpty)
}
