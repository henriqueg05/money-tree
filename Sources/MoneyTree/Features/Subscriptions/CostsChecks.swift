import Foundation
import MoneyCore

/// Regular costs, with invented rows and a fixed calendar.
func costsChecks(_ check: (String, Bool) -> Void) {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Europe/Lisbon")!
    func day(_ y: Int, _ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12))! }
    func start(_ y: Int, _ m: Int, _ d: Int) -> Date { cal.startOfDay(for: day(y, m, d)) }
    let account = UUID()
    func row(_ date: Date, _ text: String, _ cents: Int) -> Transaction {
        Transaction(accountID: account, date: date, text: text, cents: cents)
    }
    func data(_ costs: [RegularCost], _ rows: [Transaction] = []) -> VaultData {
        var d = VaultData()
        d.transactions = rows
        for c in costs { d.saveCost(c) }
        return d
    }
    let now = day(2027, 3, 15)

    // One entry for a subscription that is also a cost.
    let monthlyRows = [1, 2, 3].map { row(day(2027, $0, 8), "INVENTEDFLIX", -999) }
    var plain = data([], monthlyRows)
    check("a subscription alone is listed once", plain.regularItems(now: now).map(\.id) == ["subscription:INVENTEDFLIX"])
    let flix = RegularCost(name: "Films", cents: 999, everyMonths: 1, next: day(2027, 3, 8), matchKey: "INVENTEDFLIX", added: day(2027, 3, 1))
    plain.saveCost(flix)
    let flixBook = plain.costBook(now: now, calendar: cal)
    check("a cost, its subscription and its payments count once",
          plain.regularItems(now: now).map(\.id) == [flix.id.uuidString] && flixBook.myMonthlyCents(.essential) == 999
          && flixBook.matchedIDs == Set(monthlyRows.map(\.id)) && flixBook.nextDue(flix) == start(2027, 4, 8)
          && flixBook.due(from: day(2027, 3, 1), to: day(2027, 3, 31)).isEmpty)
    check("a monthly payment is spending in full", flixBook.matches.map(\.spendingCents) == [999, 999, 999])

    // Spreading.
    let yearly = RegularCost(name: "Cover", cents: 10_000, everyMonths: 12, next: day(2027, 5, 20), matchKey: "INVENTED INSURER",
                             added: day(2027, 3, 1), alreadyPutByCents: 999)
    var book = data([yearly]).costBook(now: now, calendar: cal)
    check("the first cycle splits what is missing over the months left, to the cent",
          book.firstCycleParts(yearly) == [3_001, 3_000, 3_000] && book.firstCycleParts(yearly).reduce(999, +) == 10_000)
    check("later cycles split the amount over the interval",
          book.laterParts(yearly).reduce(0, +) == 10_000 && book.laterParts(yearly).count == 12 && Set(book.laterParts(yearly)) == [833, 834]
          && book.setAside(yearly, in: day(2027, 6, 1)) == 834 && book.setAside(yearly, in: day(2027, 4, 1)) == 3_000
          && book.setAside(yearly, in: day(2027, 2, 1)) == 0)
    check("what should be put by counts the months gone", book.shouldBePutBy(yearly, asOf: day(2027, 3, 30)) == 999
          && book.shouldBePutBy(yearly, asOf: day(2027, 5, 1)) == 7_000)

    let paidEarly = data([yearly], [row(day(2027, 5, 16), "INVENTED INSURER", -10_500)]).costBook(now: day(2027, 6, 2), calendar: cal)
    check("a payment a few days early moves the date on and is taken from what was put by",
          paidEarly.matches.map(\.coveredCents) == [10_000] && paidEarly.matches.map(\.spendingCents) == [500]
          && paidEarly.nextDue(yearly) == start(2028, 5, 20) && !paidEarly.isOverdue(yearly)
          && paidEarly.shouldBePutBy(yearly, asOf: day(2027, 8, 1)) == 834 * 2)
    check("another amount raises the question", paidEarly.amountQuestion(yearly) == 10_500 && book.amountQuestion(yearly) == nil)
    var kept = yearly
    kept.keptCents = 10_500
    check("an amount he kept is not asked again", paidEarly.amountQuestion(kept) == nil)

    let late = data([yearly], [row(day(2027, 5, 29), "INVENTED INSURER", -10_000)]).costBook(now: day(2027, 6, 2), calendar: cal)
    let tooLate = data([yearly], [row(day(2027, 6, 2), "INVENTED INSURER", -10_000)]).costBook(now: day(2027, 6, 2), calendar: cal)
    check("a payment a few days late counts, one far past the date does not",
          late.matches.count == 1 && tooLate.matches.isEmpty && tooLate.isOverdue(yearly))

    let thisMonth = RegularCost(name: "Fee", cents: 2_500, everyMonths: 12, next: day(2027, 3, 28), added: day(2027, 3, 10))
    book = data([thisMonth]).costBook(now: now, calendar: cal)
    check("due this month is all of it now", book.firstCycleParts(thisMonth) == [2_500] && !book.isOverdue(thisMonth))

    let old = RegularCost(name: "Licence", cents: 4_000, everyMonths: 6, next: day(2027, 2, 10), added: day(2027, 3, 1))
    var overdue = data([old])
    book = overdue.costBook(now: now, calendar: cal)
    check("unpaid past the date is overdue and owed in full",
          book.isOverdue(old) && book.firstCycleParts(old) == [4_000] && book.shouldBePutBy(old, asOf: now) == 4_000
          && book.due(from: day(2027, 1, 1), to: now).map(\.myCents) == [4_000])
    check("mark paid moves it on", overdue.markCostPaid(old.id, now: now, calendar: cal)
          && overdue.costBook(now: now, calendar: cal).nextDue(overdue.regularCosts[0]) == start(2027, 8, 10))

    let monthOnly = RegularCost(name: "Domain", cents: 1_500, everyMonths: 12, next: day(2027, 3, 1), monthOnly: true, added: day(2027, 1, 1))
    book = data([monthOnly]).costBook(now: now, calendar: cal)
    check("a month alone is not overdue until it has passed", !book.isOverdue(monthOnly) && book.nextDue(monthOnly) == start(2027, 3, 31))

    // Set-asides and what a payment counts add up to the cost, once.
    book = data([old]).costBook(now: now, calendar: cal)
    let catchUp = (3...8).map { book.setAside(old, in: day(2027, $0, 1)) }
    check("a cost added overdue also catches up the next cycle's months",
          catchUp.reduce(0, +) == 8_000 && catchUp[0] > 4_000 && book.shouldBePutBy(old, asOf: day(2027, 9, 1)) == 8_000)

    let turn = RegularCost(name: "Cover", cents: 9_000, everyMonths: 12, next: day(2027, 5, 5), matchKey: "INVENTED INSURER",
                           added: day(2027, 3, 1))
    book = data([turn], [row(day(2027, 4, 28), "INVENTED INSURER", -9_000)]).costBook(now: day(2027, 4, 29), calendar: cal)
    check("paid in the month before its date, the last part is not counted twice",
          book.matches.map(\.spendingCents) == [0] && (3...5).map { book.setAside(turn, in: day(2027, $0, 1)) }.reduce(0, +) == 9_000)

    let settled = RegularCost(name: "Licence", cents: 12_000, everyMonths: 12, next: day(2027, 2, 27), matchKey: "INVENTED MAKER",
                              added: day(2027, 3, 1))
    book = data([settled], [row(day(2027, 2, 27), "INVENTED MAKER", -12_000)]).costBook(now: now, calendar: cal)
    check("a date paid before the cost was added asks nothing again", book.setAside(settled, in: now) == 1_000)

    var earlier = old
    earlier.matchKey = "INVENTED MAKER"
    book = data([earlier], [row(day(2027, 2, 12), "INVENTED MAKER", -4_000)]).costBook(now: now, calendar: cal)
    check("nor does an earlier payment of a cost added overdue", book.matches.map(\.spendingCents) == [4_000])
    let lateAdded = RegularCost(name: "Fee", cents: 4_000, everyMonths: 6, next: day(2027, 2, 27), matchKey: "INVENTED MAKER",
                                added: day(2027, 3, 1))
    book = data([lateAdded], [row(day(2027, 3, 3), "INVENTED MAKER", -4_000)]).costBook(now: now, calendar: cal)
    check("an overdue date paid after adding comes out of what was set aside", book.matches.map(\.spendingCents) == [0])

    // Days a month does not have.
    let endOfMonth = RegularCost(name: "Rent", cents: 100, everyMonths: 1, next: day(2027, 1, 31), added: day(2027, 1, 1))
    book = data([endOfMonth]).costBook(now: day(2027, 1, 1), calendar: cal)
    check("day 31 clamps without drifting", book.due(from: day(2027, 1, 1), to: day(2027, 4, 30)).map(\.date)
          == [start(2027, 1, 31), start(2027, 2, 28), start(2027, 3, 31), start(2027, 4, 30)])
    let leap = RegularCost(name: "Leap", cents: 100, everyMonths: 12, next: day(2028, 2, 29), added: day(2028, 1, 1))
    book = data([leap]).costBook(now: day(2028, 1, 1), calendar: cal)
    check("29 February returns in the next leap year", book.due(from: day(2028, 1, 1), to: day(2032, 3, 1)).map(\.date)
          == [start(2028, 2, 29), start(2029, 2, 28), start(2030, 2, 28), start(2031, 2, 28), start(2032, 2, 29)])

    // Family and shared.
    let theirs = RegularCost(name: "Phone", cents: 2_000, everyMonths: 1, next: day(2027, 1, 5), paidBy: .family, added: day(2027, 1, 1))
    let halves = RegularCost(name: "Gym", cents: 6_000, everyMonths: 2, next: day(2027, 4, 5), importance: .optional,
                             paidBy: .shared, myPartCents: 2_000, added: day(2027, 3, 1))
    let family = data([theirs, halves])
    book = family.costBook(now: now, calendar: cal)
    check("family-paid counts nothing and never becomes overdue",
          theirs.myCents == 0 && book.setAside(theirs, in: now) == 0 && !book.isOverdue(theirs) && book.nextDue(theirs) == start(2027, 4, 5))
    check("shared counts my part, the family the rest",
          book.myMonthlyCents(.optional) == 1_000 && book.myMonthlyCents(.essential) == 0 && family.familyCoversMonthlyCents == 4_000
          && book.firstCycleParts(halves) == [1_000, 1_000])

    // Suggestions.
    let gym = [1, 2, 3].map { row(day(2027, $0, 3), "INVENTED CLUB", -3_000) } + [row(day(2027, 3, 12), "INVENTED CLUB", -700)]
    var suggested = data([], gym + [row(day(2026, 3, 1), "INVENTED TUTOR", -5_000)])
    check("a monthly repeat is suggested and counts nothing until added",
          suggested.costSuggestions(now: now, calendar: cal).map(\.key) == ["INVENTED CLUB"]
          && suggested.costSuggestions(now: now, calendar: cal).first?.cents == 3_000
          && suggested.costSuggestions(now: now, calendar: cal).first?.next == day(2027, 4, 3) && suggested.regularCosts.isEmpty)
    check("a dismissed suggestion does not come back", suggested.dismissCostSuggestion("INVENTED CLUB")
          && suggested.costSuggestions(now: now, calendar: cal).isEmpty)
    let yearApart = [row(day(2026, 2, 10), "INVENTED SOCIETY", -8_000), row(day(2026, 8, 1), "INVENTED SOCIETY", -500),
                     row(day(2027, 2, 12), "INVENTED SOCIETY", -8_200)]
    let annual = data([], yearApart)
    check("two payments a year apart suggest an annual cost", annual.canFindAnnualCosts(now: now, calendar: cal)
          && annual.costSuggestions(now: now, calendar: cal).map(\.everyMonths) == [12] && annual.annualCostIdeas(now: now, calendar: cal).isEmpty)
    let short = data([], [row(day(2026, 4, 1), "INVENTED", -100)])
    check("under 13 months, annual costs cannot be found yet", !short.canFindAnnualCosts(now: now, calendar: cal)
          && !short.annualCostIdeas(now: now, calendar: cal).isEmpty)

    // Ordinary shopping is not a regular cost; a gym-like charge still is.
    // The starter's categories and rules, so that CONTINENTE is known as a supermarket.
    var shopping = VaultData.starter()
    let groceries = shopping.categories.first { $0.name == "Groceries" }?.id
    let shopMonths = [(2026, 11), (2026, 12), (2027, 1), (2027, 2)]
    let labelled = shopMonths.map { Transaction(accountID: account, date: day($0.0, $0.1, 6), text: "INVENTED MARKET", cents: -4_000, categoryID: groceries) }
    let known = shopMonths.map { row(day($0.0, $0.1, 6), "COMPRA CONTINENTE", -4_000) }
    let fitness = shopMonths.map { row(day($0.0, $0.1, 6), "INVENTED FITNESS", -3_000) }
    shopping.transactions = labelled + known
    check("a supermarket, labelled or known by its word, is neither suggested nor a subscription",
          shopping.costSuggestions(now: now, calendar: cal).isEmpty && shopping.subscriptions(now: now).isEmpty)
    shopping.transactions += fitness
    check("a steady gym-like charge is still a subscription, the supermarket is not",
          shopping.subscriptions(now: now).map(\.key) == ["INVENTED FITNESS"] && shopping.costSuggestions(now: now, calendar: cal).isEmpty)

    // The demo: its plan covers its essentials, and no everyday shopping is suggested.
    let demo = Demo.make()
    let demoPlan = demo.plan()
    let everyday = Set(demo.categories.filter { ["Groceries", "Eating out", "Shopping"].contains($0.name) }.map(\.id))
    func isShopping(_ key: String) -> Bool {
        demo.transactions.filter { $0.text.merchantKey == key }.contains { $0.categoryID.map { everyday.contains($0) } == true }
    }
    let demoKeys = demo.costSuggestions().map(\.key) + demo.subscriptions().map(\.key)
    check("the demo plan covers its essentials and suggests no everyday shopping",
          demoPlan.fit.gapCents == 0 && demoPlan.fit.essentialNeedCents <= demoPlan.fit.plain.essential
          && !demoKeys.contains(where: isShopping))
    // The demo's current month: essentials spent so far are not above the plan.
    let christmas = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 12))!
    let christmasPlan = Demo.make(now: christmas).plan(now: christmas)
    check("the demo's essentials this month are not above the plan",
          christmasPlan.month.real.essential <= christmasPlan.fit.fitted.essential)

    costQuestionChecks(check)

    // A vault from before this section.
    let json = """
    {"version":2,"accounts":[{"id":"00000000-0000-0000-0000-0000000000A1","name":"Test bank","kind":"Current","openingCents":5000}],
     "categories":[],"transactions":[],"rules":[],"goals":[],"holdings":[],"ignoredSubscriptions":["INVENTED GYM"],
     "sections":{"other":{"a":1}}}
    """
    do {
        var was = try JSONDecoder().decode(VaultData.self, from: Data(json.utf8))
        let empty = was.regularCosts.isEmpty && was.dismissedCosts.isEmpty
        was.saveCost(yearly)
        let again = try JSONDecoder().decode(VaultData.self, from: JSONEncoder().encode(was))
        check("an older vault opens, and saving keeps the rest", empty && again.regularCosts == [yearly]
              && again.accounts.map(\.openingCents) == [5_000] && again.ignoredSubscriptions == ["INVENTED GYM"]
              && again.sections.keys == ["other", "regularCosts"])
    } catch { check("regular costs: \(error.localizedDescription)", false) }
}

/// Asking whether a payment is a cost's, with invented rows.
private func costQuestionChecks(_ check: (String, Bool) -> Void) {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Europe/Lisbon")!
    func day(_ y: Int, _ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12))! }
    let account = UUID()
    let home = MoneyCore.Category("Home", "house", tax: .housing, role: .home)
    let groceries = MoneyCore.Category("Groceries", "cart", tax: .general)
    let eating = MoneyCore.Category("Eating out", "fork.knife", tax: .restaurants)
    let car = MoneyCore.Category("Car and rides", "car", tax: .general)
    func row(_ date: Date, _ text: String, _ cents: Int, _ category: MoneyCore.Category? = nil) -> Transaction {
        Transaction(accountID: account, date: date, text: text, cents: cents, categoryID: category?.id)
    }
    let gym = RegularCost(name: "Gym", cents: 3_000, everyMonths: 1, next: day(2027, 3, 8), matchKey: "INVENTED GYM",
                          added: day(2027, 3, 1))
    let rent = RegularCost(name: "Rent", cents: 40_000, everyMonths: 1, next: day(2027, 3, 8), categoryID: home.id,
                           matchKey: "INVENTED LANDLORD", added: day(2027, 3, 1))
    func data(_ costs: [RegularCost], _ rows: [Transaction]) -> VaultData {
        var d = VaultData()
        d.categories = [home, groceries, eating, car]
        d.transactions = rows
        for c in costs { d.saveCost(c) }
        return d
    }
    let now = day(2027, 3, 25)
    func asked(_ d: VaultData, at date: Date = day(2027, 3, 25)) -> [CostQuestion] { d.costQuestions(now: date, calendar: cal) }
    func matched(_ d: VaultData, at date: Date = day(2027, 3, 25)) -> Set<UUID> { d.costBook(now: date, calendar: cal).matchedIDs }

    let dearer = row(day(2027, 3, 9), "INVENTED GYM", -4_200)
    let lateRow = row(day(2027, 3, 22), "INVENTED GYM", -3_000)
    let renamed = row(day(2027, 3, 9), "INVENTED PROPERTY", -40_000)
    for (title, d, r, reason) in [("amount", data([gym], [dearer]), dearer, CostQuestion.Reason.amount),
                                  ("day", data([gym], [lateRow]), lateRow, .day),
                                  ("merchant", data([rent], [renamed]), renamed, .merchant)] {
        check("another \(title) asks and does not match by itself",
              asked(d).map(\.movementID) == [r.id] && asked(d).first?.reason == reason && matched(d).isEmpty)
        check("another \(title): the plan says it may be counted twice until answered",
              PlanText.countedTwice(asked(d))?.contains("may be counted twice") == true)

        var yes = d
        let answered = asked(yes).first.map { yes.answerCostQuestion($0, yes: true) } == true
        check("another \(title): yes matches that payment and nothing is asked",
              answered && matched(yes) == [r.id] && asked(yes).isEmpty && PlanText.countedTwice(asked(yes)) == nil)

        var no = d
        let refused = asked(no).first.map { no.answerCostQuestion($0, yes: false) } == true
        check("another \(title): no is remembered and not asked again", refused && asked(no).isEmpty && matched(no).isEmpty)
    }

    var moved = data([rent], [renamed])
    if let q = asked(moved).first { moved.answerCostQuestion(q, yes: true) }
    let nextMonth = row(day(2027, 4, 8), "INVENTED PROPERTY", -40_000)
    moved.transactions.append(nextMonth)
    check("yes remembers the merchant, and its next payment matches without asking",
          matched(moved, at: day(2027, 4, 10)) == [renamed.id, nextMonth.id] && asked(moved, at: day(2027, 4, 10)).isEmpty
          && moved.regularCosts.first?.keys == ["INVENTED LANDLORD", "INVENTED PROPERTY"])

    var other = data([rent], [renamed])
    if let q = asked(other).first { other.answerCostQuestion(q, yes: false) }
    other.transactions.append(row(day(2027, 4, 8), "INVENTED PROPERTY", -40_000))
    check("a merchant he said is not the cost's is not asked about again", asked(other, at: day(2027, 4, 10)).isEmpty)

    var removed = moved
    removed.removeCost(rent.id)
    removed.saveCost(rent)
    check("deleting a cost forgets its answers", matched(removed, at: day(2027, 4, 10)).isEmpty)

    // Everyday shopping.
    let pass = RegularCost(name: "Pass", cents: 4_000, everyMonths: 1, next: day(2027, 3, 8), categoryID: car.id, added: day(2027, 3, 1))
    let meal = RegularCost(name: "Meals", cents: 3_000, everyMonths: 1, next: day(2027, 3, 8), added: day(2027, 3, 1))
    let shopping = [row(day(2027, 3, 6), "INVENTED MARKET", -40_000, groceries), row(day(2027, 3, 9), "INVENTED FUEL", -4_000, car),
                    row(day(2027, 3, 8), "INVENTED TASCA", -3_000, eating), row(day(2027, 3, 10), "INVENTED KIOSK", -2_900),
                    row(day(2027, 3, 4), "INVENTED CORNER", -3_000), row(day(2027, 3, 11), "INVENTED CORNER", -3_000),
                    row(day(2027, 3, 9), "INVENTED GYM", -900)]
    check("groceries, fuel, restaurants and other shopping ask nothing", asked(data([gym, rent, pass, meal], shopping)).isEmpty)

    var moving = row(day(2027, 3, 9), "INVENTED GYM", -4_200)
    moving.isTransfer = true
    check("transfers and money in ask nothing", asked(data([gym], [moving, row(day(2027, 3, 9), "INVENTED GYM", 4_200)])).isEmpty)
    let paid = row(day(2027, 3, 8), "INVENTED GYM", -3_000)
    check("nothing is asked once the date is paid",
          asked(data([gym], [paid, row(day(2027, 3, 16), "INVENTED GYM", -4_200)])).isEmpty)
    var theirs = gym
    theirs.payer = RegularCost.Payer.family.rawValue
    check("nor for a cost the family pays", asked(data([theirs], [dearer])).isEmpty)
    var shared = gym
    shared.payer = RegularCost.Payer.shared.rawValue
    shared.myPartCents = 1_000
    check("a shared cost asks about my part too", asked(data([shared], [row(day(2027, 3, 9), "INVENTED GYM", -1_400)])).count == 1)
    check("one question for each payment, the cost's own merchant first",
          asked(data([rent, gym], [renamed, dearer])).map(\.movementID) == [dearer.id, renamed.id])

    // A section from before the answers were kept.
    let json = """
    {"version":2,"accounts":[],"categories":[],"transactions":[],"rules":[],"goals":[],"holdings":[],"ignoredSubscriptions":[],
     "sections":{"regularCosts":{"dismissed":["INVENTED CLUB"],"costs":[{"id":"00000000-0000-0000-0000-0000000000C1",
     "name":"Gym","cents":3000,"everyMonths":1,"next":826000000,"kind":"essential","payer":"me","added":825000000}]}}}
    """
    do {
        var was = try JSONDecoder().decode(VaultData.self, from: Data(json.utf8))
        let read = was.regularCosts.map(\.name) == ["Gym"] && was.regularCosts.first?.otherKeys == nil
            && was.dismissedCosts == ["INVENTED CLUB"] && asked(was, at: now).isEmpty
        was.saveCost(rent)
        let again = try JSONDecoder().decode(VaultData.self, from: JSONEncoder().encode(was))
        check("a cost section without answers still opens, and nothing is lost",
              read && again.regularCosts.map(\.name) == ["Gym", "Rent"] && again.dismissedCosts == ["INVENTED CLUB"])
    } catch { check("cost questions: \(error.localizedDescription)", false) }
}
