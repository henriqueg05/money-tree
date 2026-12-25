import Foundation
import MoneyCore

/// The monthly plan, with invented rows and a fixed calendar.
func planChecks(_ check: (String, Bool) -> Void) {
    typealias Category = MoneyCore.Category
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Europe/Lisbon")!
    func day(_ y: Int, _ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12))! }
    func start(_ y: Int, _ m: Int, _ d: Int) -> Date { cal.startOfDay(for: day(y, m, d)) }
    let account = Account(name: "Invented bank", kind: .current)
    let groceries = Category("Groceries", "cart", tax: .general), eating = Category("Eating out", "fork.knife", tax: .restaurants)
    let casino = Category("Casino", "dice"), fees = Category("Bank fees", "building.columns")
    let rent = Category("Home", "house", role: .home), pay = Category("Income", "arrow.down.circle", role: .income)
    func row(_ date: Date, _ text: String, _ cents: Int, _ category: Category? = nil) -> Transaction {
        Transaction(accountID: account.id, date: date, text: text, cents: cents, categoryID: category?.id)
    }
    /// `upTo` adds an empty transfer on that day, so that the imports reach the end of the months looked at.
    func data(_ rows: [Transaction] = [], upTo: Date? = day(2027, 3, 31)) -> VaultData {
        var d = VaultData()
        d.accounts = [account]
        d.categories = [groceries, eating, casino, fees, rent, pay]
        d.transactions = rows
        if let upTo {
            var end = row(upTo, "INVENTED MOVE", 0)
            end.isTransfer = true
            d.transactions.append(end)
        }
        return d
    }
    let now = day(2027, 4, 10)
    func allowance(_ cents: Int) -> PlanIncome { PlanIncome(name: "Allowance", kind: .allowance, cents: cents, day: 1) }
    func plan(_ d: VaultData) -> PlanSummary { d.plan(now: now, calendar: cal) }

    // Parts.
    let totals = [0, 1, 2, 3, 7, 99, 101, 33_333, 100_001]
    check("the three parts add to the income to the cent, however small", totals.allSatisfy { t in
        [PlanRules.defaultSplit, PlanRules.saveTenSplit, PlanSplit(essential: 33, optional: 33, saving: 34)].allSatisfy {
            PlanRules.fit(income: t, split: $0, essential: 0, hasEssentials: false).fitted.total == t
        }
    } && PlanRules.parts(of: 1, weights: [50, 30, 20]) == [1, 0, 0] && PlanRules.parts(of: 100, weights: [1, 1, 1]) == [34, 33, 33])

    var d = data()
    check("custom percentages must add to 100",
          !d.setPlanSplit(.custom, custom: PlanSplit(essential: 50, optional: 30, saving: 10))
          && d.setPlanSplit(.custom, custom: PlanSplit(essential: 40, optional: 30, saving: 30)) && d.planSettings.split.saving == 30
          && d.setPlanSplit(.saveTen) && d.planSettings.split == PlanSplit(essential: 50, optional: 40, saving: 10))

    // Fit.
    let half = PlanRules.defaultSplit
    let above = PlanRules.fit(income: 100_000, split: half, essential: 70_000, hasEssentials: true)
    let far = PlanRules.fit(income: 100_000, split: half, essential: 90_000, hasEssentials: true)
    let over = PlanRules.fit(income: 100_000, split: half, essential: 120_000, hasEssentials: true)
    let under = PlanRules.fit(income: 100_000, split: half, essential: 20_000, hasEssentials: true)
    check("essentials above their share come out of optional first, then saving",
          above.fitted == PlanParts(essential: 70_000, optional: 10_000, saving: 20_000)
          && far.fitted == PlanParts(essential: 90_000, optional: 0, saving: 10_000) && far.message != nil && far.gapCents == 0)
    check("essentials above the income show the gap and leave nothing else",
          over.fitted == PlanParts(essential: 100_000, optional: 0, saving: 0) && over.gapCents == 20_000 && over.message != nil
          && PlanRules.fit(income: 0, split: half, essential: 5, hasEssentials: true).gapCents == 5)
    check("essentials below their share leave the rest to saving",
          under.fitted == PlanParts(essential: 20_000, optional: 30_000, saving: 50_000) && under.message == nil)

    d = data()
    d.savePlanIncome(allowance(60_000))
    var p = plan(d)
    check("with no history the plain split is kept",
          p.fit.fitted == PlanParts(essential: 30_000, optional: 18_000, saving: 12_000) && p.usual.monthsUsed == 0
          && !p.fund.ready && p.order.investCents == 0 && p.order.unallocatedCents == 12_000 && p.limits.isEmpty)

    // Kinds.
    check("kinds have defaults, and the owner's choice wins",
          d.planKind(of: groceries.id) == .essential && d.planKind(of: rent.id) == .essential && d.planKind(of: fees.id) == .essential
          && d.planKind(of: eating.id) == .optional && d.planKind(of: casino.id) == .optional && d.planKind(of: pay.id) == nil
          && d.setPlanKind(.saving, for: casino.id) && d.planKind(of: casino.id) == .saving
          && d.setPlanKind(nil, for: casino.id) && d.planKind(of: casino.id) == .optional)

    // Usual spending.
    var moved = row(day(2027, 2, 5), "INVENTED MOVE", -90_000)
    moved.isTransfer = true
    let history = [row(day(2027, 1, 1), "INVENTED SHOP", -10_000, groceries), row(day(2027, 2, 3), "INVENTED SHOP", -30_000, groceries),
                   row(day(2027, 3, 3), "INVENTED SHOP", -14_000, groceries), row(day(2027, 2, 9), "INVENTED TASCA", -6_000, eating),
                   row(day(2027, 3, 9), "INVENTED TASCA", -9_000, eating), row(day(2027, 3, 11), "INVENTED UNKNOWN", -500),
                   row(day(2027, 2, 11), "INVENTED UNKNOWN", -700), row(day(2027, 1, 11), "INVENTED UNKNOWN", -900), moved]
    var usual = data(history).planUsual(now: now, calendar: cal)
    func line(_ c: Category?) -> Int { usual.lines.first { $0.categoryID == c?.id }?.cents ?? 0 }
    check("usual spending is the median of three months, empty months counting nothing, transfers never",
          usual.monthsUsed == 3 && line(groceries) == 14_000 && line(eating) == 6_000 && line(nil) == 700
          && usual.essentialCents == 14_000 && usual.optionalCents == 6_000 && usual.unlabelledCents == 700)
    usual = data([row(day(2027, 2, 20), "INVENTED SHOP", -99_000, groceries), row(day(2027, 3, 3), "INVENTED SHOP", -8_000, groceries)])
        .planUsual(now: now, calendar: cal)
    check("a month the rows start within is not complete", usual.monthsUsed == 1 && usual.essentialCents == 8_000)

    // Only complete months count.
    let older = [row(day(2026, 11, 1), "INVENTED SHOP", -10_000, groceries), row(day(2026, 11, 28), "INVENTED TUTORING", 9_000),
                 row(day(2026, 11, 28), "INVENTED PARENT", 25_000), row(day(2026, 12, 3), "INVENTED SHOP", -30_000, groceries),
                 row(day(2026, 12, 28), "INVENTED TUTORING", 4_000), row(day(2026, 12, 28), "INVENTED PARENT", 25_000),
                 row(day(2027, 1, 9), "INVENTED TASCA", -6_000, eating), row(day(2027, 1, 30), "INVENTED SHOP", -14_000, groceries),
                 row(day(2027, 1, 30), "INVENTED TUTORING", 7_000)]
    var stale = data(older, upTo: nil)
    stale.savePlanIncome(PlanIncome(name: "Lessons", kind: .irregular, cents: 5_000, day: 6, matchText: "tutoring"))
    let then = stale.plan(now: day(2027, 2, 1), calendar: cal), later = plan(stale)
    check("months after the newest row change nothing",
          later.usual.months == then.usual.months && later.usual.monthsUsed == 3 && later.usual.lines == then.usual.lines
          && later.fund.monthlyCents == then.fund.monthlyCents && later.fund.monthlyCents > 0 && later.limits == then.limits
          && later.incomeCents == 4_000 && then.incomeCents == 4_000
          && stale.planProposals(now: now, calendar: cal) == stale.planProposals(now: day(2027, 2, 1), calendar: cal)
          && stale.planProposals(now: now, calendar: cal).map(\.cents) == [25_000])
    check("a covered month with nothing in a category counts as zero",
          later.usual.lines.first { $0.categoryID == eating.id } == nil
          && later.usual.lines.first { $0.categoryID == groceries.id }?.cents == 14_000)
    check("the screen says which months and how old the newest row is",
          PlanText.months(later.usual, now: now, calendar: cal)
          == "Usual spending is the middle of November 2026, December 2026 and January. The newest row is 70 days old.")
    let halfway = data([row(day(2027, 1, 1), "INVENTED SHOP", -10_000, groceries), row(day(2027, 1, 30), "INVENTED SHOP", -1, eating),
                     row(day(2027, 2, 10), "INVENTED SHOP", -500, groceries)], upTo: nil)
    check("a month the imports stop half way through is left out",
          halfway.planUsual(now: now, calendar: cal).months == [PlanMonth(year: 2027, month: 1)])
    var synced = halfway
    synced.bank = BankState(links: [BankLink(key: "invented", name: "Invented", accountID: account.id)], lastUpdate: day(2027, 3, 2))
    check("unless the bank was updated after it ended", synced.planUsual(now: now, calendar: cal).monthsUsed == 2)
    var none = data([row(day(2027, 3, 3), "INVENTED SHOP", -8_000, groceries)], upTo: nil)
    none.savePlanIncome(allowance(60_000))
    check("with no complete month there is no usual spending",
          plan(none).usual.lines.isEmpty && plan(none).usual.monthsUsed == 0 && !plan(none).fund.ready && plan(none).limits.isEmpty)

    // Costs count once.
    var costs = data([row(day(2027, 1, 1), "INVENTED SHOP", -10_000, groceries)]
        + [1, 2, 3].map { row(day(2027, $0, 8), "INVENTED RENT", -20_000, rent) })
    costs.saveCost(RegularCost(name: "Rent", cents: 20_000, everyMonths: 1, next: day(2027, 4, 8), categoryID: rent.id,
                               matchKey: "INVENTED RENT", added: day(2027, 1, 1)))
    costs.saveCost(RegularCost(name: "Phone", cents: 2_000, everyMonths: 1, next: day(2027, 4, 5), paidBy: .family, added: day(2027, 1, 1)))
    usual = costs.planUsual(now: now, calendar: cal)
    check("a cost's payments are left out and its set-aside counted once, the family's not at all",
          usual.essentialCents == 20_000 && usual.costLines.map(\.cents) == [20_000] && line(rent) == 0)

    // Annual payment month.
    let insurance = RegularCost(name: "Cover", cents: 12_000, everyMonths: 12, next: day(2027, 4, 5), matchKey: "INVENTED INSURER",
                                added: day(2026, 12, 1))
    var annual = data([row(day(2027, 4, 5), "INVENTED INSURER", -12_000)])
    annual.saveCost(insurance)
    let aside = annual.costBook(now: now, calendar: cal).setAside(insurance, in: now)
    var figures = annual.planMonthFigures(planned: PlanParts(essential: 30_000, optional: 0, saving: 0), now: now, calendar: cal)
    check("the month an annual cost is paid counts only that month's part",
          aside == 2_400 && figures.real.essential == 2_400 && figures.leftCents == 27_600)

    // No complete month yet.
    var fresh = data()
    fresh.savePlanIncome(allowance(100_000))
    fresh.saveCost(RegularCost(name: "Rent", cents: 20_000, everyMonths: 1, next: day(2027, 4, 28), added: day(2027, 4, 1)))
    var early = plan(fresh)
    check("without a complete month, a small cost does not move the unused share to saving",
          early.fit.fitted == PlanParts(essential: 50_000, optional: 30_000, saving: 20_000) && !early.fund.ready
          && early.order.investCents == 0 && early.fund.shortCents == 0)
    fresh.saveCost(RegularCost(name: "Care", cents: 40_000, everyMonths: 1, next: day(2027, 4, 28), added: day(2027, 4, 1)))
    early = plan(fresh)
    check("without a complete month, costs above the share still come out of optional",
          early.fit.fitted == PlanParts(essential: 60_000, optional: 20_000, saving: 20_000))

    // Monthly costs still to pay.
    var bill = data()
    bill.saveCost(RegularCost(name: "Rent", cents: 20_000, everyMonths: 1, next: day(2027, 4, 28), matchKey: "INVENTED RENT",
                              added: day(2027, 4, 1)))
    let share = PlanParts(essential: 50_000, optional: 0, saving: 0)
    var waiting = bill.planMonthFigures(planned: share, now: now, calendar: cal)
    check("a monthly cost due this month is held back from what is left",
          waiting.reservedCents == 20_000 && waiting.real.essential == 0 && waiting.leftCents == 30_000)
    bill.transactions = [row(day(2027, 4, 27), "INVENTED RENT", -20_000, rent)]
    waiting = bill.planMonthFigures(planned: share, now: day(2027, 4, 27), calendar: cal)
    check("once paid it counts once, as spending", waiting.reservedCents == 0 && waiting.real.essential == 20_000
          && waiting.leftCents == 30_000)
    bill.transactions = [Transaction(accountID: account.id, date: day(2027, 4, 27), text: "INVENTED RENT", cents: -20_000,
                                     categoryID: rent.id, pending: true)]
    waiting = bill.planMonthFigures(planned: share, now: day(2027, 4, 27), calendar: cal)
    check("a payment not booked yet counts once too", waiting.reservedCents == 0 && waiting.leftCents == 30_000)

    // The fund and a year's cost due at once.
    var spike = data([1, 2, 3].map { row(day(2027, $0, 1), "INVENTED SHOP", -10_000, groceries) })
    spike.saveCost(RegularCost(name: "Cover", cents: 12_000, everyMonths: 12, next: day(2027, 4, 20), added: day(2027, 4, 1)))
    check("the fund is sized on a cost spread over the year, not on this month's catch-up",
          plan(spike).fund.monthlyCents == 11_000 && plan(spike).usual.essentialCents == 22_000)

    var huge = data()
    check("amounts too large to add up are refused", !huge.savePlanIncome(allowance(.max))
          && !huge.savePlanDebt(PlanDebt(name: "Card", owedCents: .max, monthlyCents: 0, highInterest: true))
          && !huge.setPlanInvest(.max) && !huge.setPlanNeededSoon(.max)
          && !huge.saveCost(RegularCost(name: "Cover", cents: .max, everyMonths: 12, next: now)))

    // This month and the next income.
    var month = data([row(day(2027, 4, 2), "INVENTED SHOP", -4_000, groceries), row(day(2027, 4, 3), "INVENTED UNKNOWN", -1_000),
                      row(day(2027, 4, 4), "INVENTED TASCA", -2_000, eating), row(day(2027, 4, 4), "INVENTED TASCA", 500, eating)])
    month.savePlanIncome(allowance(60_000))
    figures = month.planMonthFigures(planned: PlanParts(essential: 30_000, optional: 18_000, saving: 12_000), now: now, calendar: cal)
    check("left to spend and per day until the next income",
          figures.real == PlanParts(essential: 4_000, optional: 2_500, saving: 0) && figures.leftCents == 41_500
          && figures.nextIncome == start(2027, 5, 1) && figures.daysToIncome == 21 && figures.perDayCents == 41_500 / 21)
    var late = data()
    late.savePlanIncome(PlanIncome(name: "Late", kind: .allowance, cents: 1, day: 31))
    func next(_ date: Date) -> Date { late.planNextIncome(now: date, calendar: cal) }
    check("a day the month lacks is its last", next(day(2027, 2, 1)) == start(2027, 2, 28)
          && next(day(2028, 2, 1)) == start(2028, 2, 29) && next(day(2027, 4, 1)) == start(2027, 4, 30)
          && next(day(2027, 1, 1)) == start(2027, 1, 31) && next(day(2027, 4, 30)) == start(2027, 5, 31))

    // Income.
    var incomes = data()
    incomes.savePlanIncome(PlanIncome(name: "Ends now", kind: .grant, cents: 100, day: 5, end: PlanMonth(year: 2027, month: 4)))
    incomes.savePlanIncome(PlanIncome(name: "Ended", kind: .grant, cents: 200, day: 5, end: PlanMonth(year: 2027, month: 3)))
    incomes.savePlanIncome(PlanIncome(name: "Twelve", kind: .salary, cents: 1_000, day: 25))
    incomes.savePlanIncome(PlanIncome(name: "Fourteen", kind: .salary, cents: 3_000, day: 25, extraPays: true))
    p = plan(incomes)
    check("the end month counts, and holiday and Christmas pay stay apart",
          p.incomes.map(\.cents) == [100, 0, 1_000, 3_000] && p.incomeCents == 4_100 && p.extraYearCents == 6_000)

    var uneven = data([row(day(2027, 1, 1), "INVENTED TUTORING", 9_000), row(day(2027, 2, 6), "INVENTED TUTORING", 4_000),
                       row(day(2027, 3, 6), "INVENTED TUTORING", 7_000)])
    uneven.savePlanIncome(PlanIncome(name: "Lessons", kind: .irregular, cents: 5_000, day: 6, matchText: "tutoring"))
    var amount = uneven.planIncomes(now: now, calendar: cal)[0]
    let typed = uneven.planIncomes(now: day(2027, 1, 20), calendar: cal)[0]
    check("irregular income is the lowest of the complete months, else what was typed",
          amount.cents == 4_000 && amount.basis == .lowestOf(months: 3) && typed.cents == 5_000 && typed.basis == .typed)
    uneven.transactions.removeAll { $0.cents == 4_000 }
    uneven.transactions.append(row(day(2027, 2, 6), "INVENTED SHOP", -100, groceries))
    amount = uneven.planIncomes(now: now, calendar: cal)[0]
    check("a month without irregular income counts nothing", amount.cents == 0)

    var proposals = data([2, 3].map { row(day(2027, $0, 2), "INVENTED PARENT", 25_000) }
        + [row(day(2027, 1, 1), "INVENTED SHOP", -100), row(day(2027, 3, 9), "INVENTED ONCE", 8_000)])
    var found = proposals.planProposals(now: now, calendar: cal)
    let offered = found.map(\.cents) == [25_000] && found.map(\.day) == [2] && proposals.planSettings.incomes == nil
    proposals.savePlanIncome(PlanIncome(name: "Home", kind: .allowance, cents: 25_000, day: 2, matchText: "invented parent"))
    found = proposals.planProposals(now: now, calendar: cal)
    check("regular money in is proposed, not added, and not again once confirmed", offered && found.isEmpty)

    // Fund, goals, debts and investing.
    var saver = data([1, 2, 3].map { row(day(2027, $0, 1), "INVENTED SHOP", -10_000, groceries) })
    saver.accounts[0].openingCents = 30_000 + 20_000
    saver.savePlanIncome(allowance(100_000))
    saver.setPlanFund(account: account.id)
    let soon = Goal(name: "Trip", targetCents: 9_000, savedCents: 0, due: day(2027, 7, 1))
    let behind = Goal(name: "Old", targetCents: 1_000, savedCents: 400, due: day(2027, 4, 30))
    let distant = Goal(name: "Far", targetCents: 100_000, savedCents: 0, due: day(2035, 4, 1))
    saver.goals = [distant, soon, behind]
    p = plan(saver)
    check("the fund's size, months covered and date",
          p.fund.months == 6 && p.fund.targetCents == 60_000 && p.fund.savedCents == 20_000 && p.fund.coveredTenths == 20
          && !p.fund.ready && p.fund.shortCents == 20_000 && p.order.fundCents == 40_000 && p.fund.fullDate == day(2027, 5, 10))
    check("goals by date, late ones owed in full",
          p.order.goals.map(\.goalID) == [behind.id, soon.id, distant.id] && p.order.goals[0].late && p.order.goals[0].cents == 600
          && p.order.goals[1].cents == 3_000 && !p.order.goals[1].late)
    func adds(_ o: PlanOrder) -> Bool {
        o.debts.reduce(0) { $0 + $1.cents } + o.fundCents + o.goals.reduce(0) { $0 + $1.cents } + o.investCents + o.unallocatedCents
            == o.savingCents
    }
    check("nothing is invested below four months, and the parts add to the saving share",
          p.order.savingCents == 60_000 && p.order.investCents == 0 && adds(p.order))
    check("money needed within five years is shown", p.neededSoonCents == 10_000)
    saver.accounts[0].openingCents = 30_000 + 60_000
    p = plan(saver)
    check("with the fund full the rest is invested", p.fund.ready && p.order.fundCents == 0 && p.order.investCents > 0
          && p.order.unallocatedCents == 0 && adds(p.order))
    saver.savePlanDebt(PlanDebt(name: "Card", owedCents: 5_000, monthlyCents: 40_000, highInterest: true))
    p = plan(saver)
    check("high-interest debt comes first and stops investing", p.order.debts.map(\.cents) == [5_000]
          && p.order.investCents == 0 && p.order.openDebtCents == 5_000 && adds(p.order) && p.debtIsHigh)
    saver.setPlanInvest(1_000_000, reason: "Invented reason")
    p = plan(saver)
    check("his own invest amount never passes the saving share, with its reason", p.order.investCents == p.order.savingCents
          && p.order.investIsOwn && p.order.investReason == "Invented reason" && adds(p.order))
    check("loan payments are high only above 35 percent",
          !PlanRules.debtIsHigh(payments: 35_000, income: 100_000) && PlanRules.debtIsHigh(payments: 35_001, income: 100_000))

    saver.setPlanFundMonths(2)
    let without = plan(saver).fund
    saver.saveCost(RegularCost(name: "Phone", cents: 2_000, everyMonths: 1, next: day(2027, 4, 5), paidBy: .family, added: day(2027, 1, 1)))
    let with = plan(saver).fund
    check("a smaller fund only when the family pays a cost, marked as his choice",
          without.months == 4 && !without.ownChoice && with.months == 2 && with.ownChoice)

    // The order of saving. A month costs 100 euros, so 4 months are 400 and the target of 6 is 600.
    /// The saving share is 600 euros; an amount of his own to invest leaves `left` of it.
    func ordered(saved: Int, left: Int? = nil, months: Int = 6) -> PlanSummary {
        var d = data([1, 2, 3].map { row(day(2027, $0, 1), "INVENTED SHOP", -10_000, groceries) })
        d.accounts[0].openingCents = 30_000 + saved
        d.savePlanIncome(allowance(100_000))
        d.setPlanFund(account: account.id)
        d.setPlanFundMonths(months)
        if months < 4 {
            d.saveCost(RegularCost(name: "Phone", cents: 2_000, everyMonths: 1, next: day(2027, 4, 5), paidBy: .family,
                                   added: day(2027, 1, 1)))
        }
        d.goals = [Goal(name: "Far", targetCents: 100_000_000, savedCents: 0, due: day(2028, 4, 1))]
        if let left { d.setPlanInvest(60_000 - left, reason: "Invented reason") }
        return plan(d)
    }
    func goes(_ p: PlanSummary, fund: Int) -> Bool {
        p.order.savingCents == 60_000 && p.order.fundCents == fund && adds(p.order)
    }
    p = ordered(saved: 20_000, left: 15_000)
    check("below four months the fund takes all that is left", goes(p, fund: 15_000) && p.order.goals[0].cents == 0)
    p = ordered(saved: 30_000, left: 20_000)
    check("crossing four months in one month, only what is above is halved", goes(p, fund: 15_000) && p.order.goals[0].cents == 5_000)
    p = ordered(saved: 45_000, left: 10_000)
    check("between four months and the target the fund takes half", goes(p, fund: 5_000) && p.order.goals[0].cents == 5_000)
    check("the half never passes what is missing to the target", goes(ordered(saved: 58_000, left: 10_000), fund: 2_000))
    p = ordered(saved: 45_000, left: 10_001)
    check("the odd cent goes to the fund", goes(p, fund: 5_001) && p.order.goals[0].cents == 5_000)
    p = ordered(saved: 5_000, months: 2)
    check("a target below four months comes whole first", p.fund.targetCents == 20_000 && goes(p, fund: 15_000)
          && p.order.goals[0].cents == 45_000)
    // 150 euros this month, 50 and half of 100 the next, then 75 a month for the last 150.
    check("the fund's date counts the slower pace above four months",
          ordered(saved: 20_000, left: 15_000).fund.fullDate == day(2027, 8, 10))
    var unknown = data()
    unknown.savePlanIncome(allowance(100_000))
    unknown.saveCost(RegularCost(name: "Rent", cents: 20_000, everyMonths: 1, next: day(2027, 4, 28), added: day(2027, 4, 1)))
    p = plan(unknown)
    check("without a known month's cost the whole fund still comes first", p.order.savingCents == 20_000
          && p.fund.targetCents == 120_000 && p.order.fundCents == 20_000 && adds(p.order))

    // Limits and budgets.
    var limited = data([1, 2, 3].flatMap {
        [row(day(2027, $0, 1), "INVENTED TASCA", -20_000, eating), row(day(2027, $0, 2), "INVENTED BET", -10_000, casino),
         row(day(2027, $0, 3), "INVENTED SHOP", -50_000, groceries)]
    })
    limited.savePlanIncome(allowance(60_000))
    limited.categories[1].budgetCents = 12_345
    p = plan(limited)
    check("limits are scaled to the optional share to the cent", p.fit.fitted.optional == 0 && p.limits.map(\.limitCents) == [0, 0])
    limited.savePlanIncome(PlanIncome(name: "More", kind: .allowance, cents: 20_000, day: 1))
    p = plan(limited)
    check("limits keep their proportions and show the budget beside",
          p.fit.fitted.optional == 14_000 && p.limits.map(\.limitCents) == [9_333, 4_667] && p.limits.map(\.budgetCents) == [12_345, nil])
    let before = limited
    var history2 = UndoHistory()
    let used = limited.usePlanBudgets(now: now, calendar: cal)
    let set = limited.categories.map(\.budgetCents)
    history2.record(before: before, after: limited, by: .owner)
    check("budgets are set in one change, and undoing it restores the old ones",
          used && set == [nil, 9_333, 4_667, nil, nil, nil] && history2.undo(&limited) && limited.categories == before.categories
          && history2.isEmpty)

    // What if.
    func worth(_ years: Int, _ percent: Int) -> Int { PlanRules.project(monthly: 10_000, years: years, percent: percent).cents }
    check("monthly compounding matches known values", worth(10, 0) == 1_200_000 && abs(worth(10, 3) - 1_397_414) <= 1
          && abs(worth(10, 6) - 1_638_793) <= 1 && abs(worth(5, 6) - 697_700) <= 1)
    let flat = PlanRules.project(monthly: 10_000, years: 10, percent: 0)
    check("today's money allows for rising prices", flat.todayCents == 984_418 && flat.paidInCents == 1_200_000
          && PlanRules.whatIf(monthly: 0).count == 9 && PlanRules.whatIf(monthly: 0).allSatisfy { $0.cents == 0 })

    // A vault from before this section.
    let json = """
    {"version":2,"accounts":[{"id":"00000000-0000-0000-0000-0000000000A1","name":"Test bank","kind":"Current","openingCents":5000}],
     "categories":[],"transactions":[],"rules":[],"goals":[],"holdings":[],"ignoredSubscriptions":["INVENTED GYM"],
     "sections":{"other":{"a":1}}}
    """
    do {
        var was = try JSONDecoder().decode(VaultData.self, from: Data(json.utf8))
        let empty = was.planSettings == PlanSettings() && was.plan(now: now, calendar: cal).incomeCents == 0
            && was.sections.keys == ["other"]
        let income = allowance(1_000)
        was.savePlanIncome(income)
        let again = try JSONDecoder().decode(VaultData.self, from: JSONEncoder().encode(was))
        check("a vault without a plan opens, and saving one keeps the rest", empty && again.planSettings.incomes == [income]
              && again.accounts.map(\.openingCents) == [5_000] && again.ignoredSubscriptions == ["INVENTED GYM"]
              && again.sections.keys == ["other", "plan"])
    } catch { check("plan: \(error.localizedDescription)", false) }
}
