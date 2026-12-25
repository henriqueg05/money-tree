import Foundation
import MoneyCore

/// The month in review over invented rows with fixed dates.
func monthChecks(_ check: (String, Bool) -> Void) {
    func at(_ s: String) -> Date { Statement.date(s)! }
    let account = Account(name: "Invented", kind: .current)
    let food = MoneyCore.Category("Food", "cart"), fun = MoneyCore.Category("Fun", "ticket")
    let car = MoneyCore.Category("Car", "car"), pets = MoneyCore.Category("Pets", "pawprint")
    let income = MoneyCore.Category("Income", "arrow.down.circle", role: .income)
    func row(_ date: String, _ cents: Int, _ category: MoneyCore.Category? = nil, _ text: String = "INVENTED SHOP") -> Transaction {
        Transaction(accountID: account.id, date: at(date), text: text, cents: cents, categoryID: category?.id)
    }
    /// `upTo` adds an empty transfer on that day, so that the imports reach past the months looked at.
    func data(_ rows: [Transaction], upTo: String? = "30-06-2026") -> VaultData {
        var d = VaultData()
        d.accounts = [account]
        d.categories = [food, fun, car, pets, income]
        d.transactions = rows
        if let upTo {
            var end = row(upTo, 0)
            end.isTransfer = true
            d.transactions.append(end)
        }
        return d
    }
    let may = at("15-05-2026"), april = at("15-04-2026"), june = at("15-06-2026")

    var transfer = row("03-05-2026", -5_000)
    transfer.isTransfer = true
    var transferIn = row("03-05-2026", 5_000)
    transferIn.isTransfer = true
    let totals = data([row("01-05-2026", 100_001, income), row("02-05-2026", -333, food), row("04-05-2026", -2),
                       transfer, transferIn]).monthReview(may)
    check("in, out and kept are exact to the cent", totals.income == 100_001 && totals.spent == 335 && totals.kept == 99_666)
    check("transfers are left out of the changes", data([row("01-03-2026", -100, food), row("01-04-2026", -100, food),
                                                          row("01-05-2026", -100, food), transfer]).monthReview(may).changes.isEmpty)

    var rows = [row("01-02-2026", -1_000, food), row("10-03-2026", -3_000, food), row("10-04-2026", -500, fun),
                row("10-05-2026", -5_000, food), row("11-05-2026", -500, fun)]
    let odd = data(rows).monthReview(may)
    check("the usual month is the median, with a missing category as 0",
          odd.usualMonths == 3 && odd.changes.map(\.usualCents) == [1_000, 0]
          && odd.changes.map(\.change) == [4_000, 500])
    rows.append(row("01-01-2026", -2_000, food))
    let even = data(rows).monthReview(may)
    check("an even count takes the middle two", even.usualMonths == 4
          && even.changes.first { $0.category == food.id }?.usualCents == 1_500)
    let long = data(rows + [row("10-12-2025", -1, food), row("10-11-2025", -1, food), row("01-10-2025", -1, food)])
    check("no more than 6 earlier months count", long.monthReview(may).usualMonths == 6)
    let short = data([row("01-04-2026", -100, food), row("10-05-2026", -900, food)]).monthReview(may)
    check("fewer than 2 earlier months give no changes", short.usualMonths == 1 && short.changes.isEmpty)

    // Only complete months count. Rows start on 1 January, February has none, April stops half way.
    let gaps = [row("01-01-2026", -1_000, food), row("31-01-2026", -10, fun), row("31-03-2026", -3_000, food),
                row("15-04-2026", -100, food)]
    let partly = data(gaps, upTo: nil).monthReview(april)
    check("a month only partly imported is not compared", !partly.complete && partly.changes.isEmpty && partly.usualMonths == 2)
    let after = data(gaps + [row("31-05-2026", -2_000, food)], upTo: nil).monthReview(may)
    check("a month without rows is not a month without spending", after.complete && after.usualMonths == 3
          && after.changes.first { $0.category == food.id }?.usualCents == 1_000)
    let started = data([row("02-03-2026", -900, food), row("30-04-2026", -100, food), row("31-05-2026", -100, food)],
                       upTo: nil).monthReview(may)
    check("the month the rows start within does not count", started.usualMonths == 1)
    var byHand = data(gaps, upTo: nil)
    let coins = Account(name: "Coins", kind: .cash)
    byHand.accounts.append(coins)
    byHand.transactions.append(Transaction(accountID: coins.id, date: at("31-05-2026"), text: "INVENTED COFFEE", cents: -100))
    byHand.transactions.append(Transaction(accountID: account.id, date: at("31-05-2026"), text: "INVENTED BREAD", cents: -100,
                                           pending: true))
    check("cash and pending rows do not show how far the imports reach", !byHand.monthReview(april).complete)

    var usual: [Transaction] = []
    for day in ["01-03-2026", "10-04-2026"] {
        for category in [food, fun, car, pets] { usual.append(row(day, -1_000, category)) }
    }
    let four = data(usual + [row("10-05-2026", -9_000, food), row("10-05-2026", -4_000, car), row("10-05-2026", -1_100, pets)])
    check("only the three largest changes, by size", four.monthReview(may).changes.map(\.category) == [food.id, car.id, fun.id]
          && four.monthReview(may).changes.map(\.change) == [8_000, 3_000, -1_000])

    let gym = ["05-03-2026", "05-04-2026", "05-05-2026", "05-06-2026"].map { row($0, -3_000, nil, "INVENTED GYM") }
    let joined = data(gym)
    check("a new regular charge is counted once, in the month it shows",
          joined.monthReview(may).newCharges.map(\.cents) == [3_000] && joined.monthReview(april).newCharges.isEmpty
          && joined.monthReview(june).newCharges.isEmpty)

    var cloud = data([row("07-02-2026", -700, nil, "INVENTED CLOUD"), row("07-03-2026", -700, nil, "INVENTED CLOUD"),
                      row("07-04-2026", -700, nil, "INVENTED CLOUD"), row("07-05-2026", -800, nil, "INVENTED CLOUD"),
                      row("07-06-2026", -800, nil, "INVENTED CLOUD")])
    cloud.renameMerchant(of: "INVENTED CLOUD", to: "Cloud")
    let rise = cloud.monthReview(may).priceRises
    check("a price rise shows in its month only", rise.map(\.name) == ["Cloud"] && rise.map(\.cents) == [800]
          && rise.map(\.previousCents) == [700] && cloud.monthReview(april).priceRises.isEmpty
          && cloud.monthReview(june).priceRises.isEmpty)

    var d = data([row("10-04-2026", -100, food)])
    d.goals = [Goal(name: "Invented trip", targetCents: 9_000, savedCents: 9_000, due: at("01-01-2027"))]
    check("a review is due up to day 7", d.reviewDue(now: at("07-05-2026")).map(VaultData.reviewKey) == "2026-04"
          && d.reviewDue(now: at("01-05-2026")) != nil)
    check("a review is not due from day 8", d.reviewDue(now: at("08-05-2026")) == nil)
    check("a month without rows is not due", d.reviewDue(now: at("01-07-2026")) == nil)

    let recorded = d.recordReview(april)
    check("a shown review is no longer due", recorded && d.reviewDue(now: at("02-05-2026")) == nil)
    d.goals[0].savedCents = 1
    check("recording again changes nothing", !d.recordReview(april))
    let opened = try? JSONDecoder().decode(VaultData.self, from: JSONEncoder().encode(d))
    let goals = opened?.monthReview(april).goals
    check("a shown review keeps its goals as they were, also after saving",
          goals == [ReviewGoal(name: "Invented trip", savedCents: 9_000, targetCents: 9_000)] && goals?.first?.reached == true)
    check("a month not shown yet has the goals of today", d.monthReview(may).goals.first?.savedCents == 1)
    check("the list has the latest month and the shown ones, newest first",
          d.reviewMonths(now: at("10-07-2026")).map(VaultData.reviewKey) == ["2026-04"]
          && d.reviewMonths(now: at("10-05-2026")).map(VaultData.reviewKey) == ["2026-04"]
          && data([row("10-06-2026", -100)]).reviewMonths(now: at("10-07-2026")).map(VaultData.reviewKey) == ["2026-06"])

    var yearly = data([row("01-03-2026", -1_000, car), row("10-04-2026", -1_000, car), row("01-05-2026", 50_000, income),
                       row("02-05-2026", -1_000, car), row("10-05-2026", -120_000, car, "INVENTED INSURER")])
    yearly.saveCost(RegularCost(name: "Invented insurer", cents: 120_000, everyMonths: 12, next: at("10-05-2026"),
                                added: at("01-05-2025")))
    let paid = yearly.monthReview(may)
    check("an annual payment from money put by does not overspend its month",
          paid.spent == 1_000 && paid.kept == 49_000 && paid.putByCents == 120_000 && paid.changes.isEmpty)
    check("a paid cost shows once, on the day paid",
          paid.costs.map(\.cents) == [120_000] && paid.costs.map(\.state) == [.paid]
          && paid.costs.map(\.date) == [at("10-05-2026")])

    var covered = cloud
    covered.saveCost(RegularCost(name: "Cloud", cents: 800, everyMonths: 1, next: at("07-02-2026"),
                                 matchKey: "INVENTED CLOUD", added: at("01-02-2026")))
    var coveredGym = joined
    coveredGym.saveCost(RegularCost(name: "Invented gym", cents: 3_000, everyMonths: 1, next: at("05-03-2026"),
                                    added: at("01-03-2026")))
    check("a merchant with a regular cost is not a new charge or a price rise as well",
          covered.monthReview(may).priceRises.isEmpty && covered.monthReview(may).costs.count == 1
          && coveredGym.monthReview(may).newCharges.isEmpty && coveredGym.monthReview(may).costs.count == 1
          && coveredGym.monthReview(may).spent == 3_000 && coveredGym.monthReview(may).putByCents == 0)

    var owed = data([row("10-05-2026", -100, food)])
    owed.saveCost(RegularCost(name: "Invented lessons", cents: 4_000, everyMonths: 1, next: at("20-05-2026"), added: at("01-05-2026")))
    owed.saveCost(RegularCost(name: "Invented phone", cents: 2_000, everyMonths: 1, next: at("21-05-2026"), paidBy: .family,
                              added: at("01-05-2026")))
    let open = owed.monthReview(may).costs
    if let id = owed.regularCosts.first?.id { owed.markCostPaid(id, now: at("01-06-2026")) }
    check("a cost without a payment shows as due, a family one not at all",
          open.map(\.state) == [.unpaid] && open.map(\.cents) == [4_000]
          && owed.monthReview(may).costs.map(\.state) == [.markedPaid])

    var unreadable = data([row("10-04-2026", -100, food)])
    try? unreadable.sections.set("invented nonsense", for: "reviews")
    let stored = unreadable.sections.raw(for: "reviews")
    let wrote = unreadable.recordReview(april)
    check("reviews that cannot be read are left as they are",
          stored != nil && !wrote && unreadable.sections.raw(for: "reviews") == stored
          && unreadable.reviewDue(now: at("02-05-2026")) == nil && unreadable.reviewMonths(now: at("10-05-2026")).count == 1)
}
