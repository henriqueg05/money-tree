import Foundation
import MoneyCore

/// Marking as cancelled, with invented rows and fixed dates.
func cancelChecks(_ check: (String, Bool) -> Void) {
    func at(_ s: String) -> Date { Statement.date(s)! }
    let now = at("15-06-2026")
    let cal = Calendar.current
    let bank = Account(name: "Invented", kind: .current, openingCents: 1_000_000)
    let label = MoneyCore.Category("Apps and such", "repeat", role: .subscriptions)
    let other = MoneyCore.Category("Leisure", "ticket")
    func row(_ date: String, _ cents: Int, _ text: String = "INVENTED APP", _ category: MoneyCore.Category? = label) -> Transaction {
        Transaction(accountID: bank.id, date: at(date), text: text, cents: cents, categoryID: category?.id)
    }
    func data(_ rows: [Transaction]) -> VaultData {
        var d = VaultData()
        d.accounts = [bank]
        d.categories = [label, other]
        d.transactions = rows
        return d
    }
    func total(_ d: VaultData, _ date: Date) -> Int { d.regularItems(now: date).reduce(0) { $0 + $1.myMonthlyCents(now: date) } }
    /// Daily other spending, so that there is a forecast and three complete months.
    let daily = (1...120).map { n in
        Transaction(accountID: bank.id, date: cal.date(byAdding: .day, value: -n, to: now)!,
                    text: "INVENTED SHOP \(n)", cents: -100, categoryID: other.id)
    }
    func usual(_ d: VaultData, _ date: Date) -> Int {
        d.planUsual(now: date).lines.reduce(0) { $0 + ($1.categoryID == label.id ? $1.cents : 0) }
    }
    func drop(_ d: VaultData) -> Int? { d.forecast(now: now).map { $0.startCents - $0.days.last!.cents } }

    let charges = ["20-02-2026", "20-03-2026", "20-04-2026", "20-05-2026"].map { row($0, -900) }
    let plain = data(daily + charges)
    let none = data(daily)
    var cancelled = plain
    cancelled.cancelSubscription("INVENTED APP", on: now)
    check("cancel: it leaves the total, next charges and the month's expected charges",
          total(plain, now) == 900 && total(cancelled, now) == 0 && cancelled.subscriptions(now: now).isEmpty
          && cancelled.afterNextCharges(now: now) == cancelled.balance(bank)
          && plain.afterNextCharges(now: now) == plain.balance(bank) - 900)
    check("cancel: it stays listed, with its yearly cost",
          cancelled.allSubscriptions(now: at("15-06-2027")).map(\.yearlyCents) == [10_800]
          && cancelled.regularItems(now: at("15-06-2027")).first?.cancelled == now)
    check("cancel: its past charges leave usual spending and the forecast, counted neither way",
          usual(plain, now) == 900 && usual(cancelled, now) == 0 && drop(cancelled) == drop(none)
          && (drop(plain) ?? 0) > (drop(none) ?? 0) && cancelled.transactions == plain.transactions)

    var later = plain
    later.cancelSubscription("INVENTED APP", on: at("25-06-2026"))
    check("cancel on a later date: counted until then, nothing expected from it",
          total(later, now) == 900 && later.subscriptions(now: now).count == 1 && usual(later, now) == 900
          && later.afterNextCharges(now: now) == later.balance(bank) - 900
          && total(later, at("25-06-2026")) == 0)
    var before = plain
    before.cancelSubscription("INVENTED APP", on: at("20-06-2026"))
    check("cancel on the charge's day: that charge is not expected",
          before.afterNextCharges(now: now) == before.balance(bank) && drop(before) == drop(none))

    var charged = cancelled
    charged.transactions.append(row("20-06-2026", -900))
    let after = at("21-06-2026")
    let late = charged.lateCharges(now: after)
    check("a charge after cancelling needs him",
          cancelled.lateCharges(now: after).isEmpty && late.map(\.cents) == [900] && late.first?.date == at("20-06-2026")
          && total(charged, after) == 0)
    var paidUntil = charged
    paidUntil.cancelSubscription("INVENTED APP", on: now, paidUntil: at("30-06-2026"))
    check("a charge within what was paid for does not", paidUntil.lateCharges(now: after).isEmpty)
    var accepted = charged
    if let l = late.first { accepted.acceptLateCharge(l) }
    var again = accepted
    again.transactions.append(row("20-07-2026", -900))
    check("it was the last one: that charge is accepted, a later one is reported",
          accepted.lateCharges(now: after).isEmpty && again.lateCharges(now: at("21-07-2026")).map(\.date) == [at("20-07-2026")])
    var booked = accepted
    if let i = booked.transactions.indices.last {
        booked.transactions[i].date = at("23-06-2026")
        booked.transactions[i].wasPending = "2026-6-20|-900|invented app"
    }
    check("one accepted while pending is not reported again once booked a later day",
          booked.lateCharges(now: at("24-06-2026")).isEmpty)
    var stale = data(daily + ["10-02-2026", "10-03-2026", "10-04-2026"].map { row($0, -900) })
    stale.keepSubscription("INVENTED APP", now: now)
    check("still active after a gap: no charge expected for the dates already passed",
          drop(stale) == drop(none).map { $0 + 900 })
    charged.keepSubscription("INVENTED APP", now: after)
    check("active again counts it again", total(charged, after) == 900 && charged.lateCharges(now: after).isEmpty
          && charged.unusual(now: after).isEmpty)

    // A steady merchant without the label.
    let gym = data(["10-03-2026", "10-04-2026", "10-05-2026"].map { row($0, -3_000, "INVENTED GYM", other) })
    var oldGym = gym
    oldGym.cancelSubscription("INVENTED GYM", on: now)
    let muchLater = at("15-12-2026")
    check("an old steady merchant stays in Cancelled",
          gym.allSubscriptions(now: muchLater).isEmpty && oldGym.allSubscriptions(now: muchLater).map(\.cents) == [3_000]
          && total(oldGym, muchLater) == 0 && oldGym.costSuggestions(now: muchLater).isEmpty)
    oldGym.keepSubscription("INVENTED GYM", now: muchLater)
    check("and active again lists it as counting", total(oldGym, muchLater) == 3_000 && oldGym.unusual(now: muchLater).isEmpty)

    let once = data([row("01-04-2026", -500)])
    check("an assumed interval raises no missed charge",
          data([row("10-05-2026", -500), row("20-05-2026", -1, "INVENTED OTHER", other)]).unusual(now: at("30-06-2026")).isEmpty
          && once.allSubscriptions(now: now).first?.assumed == true)

    // A yearly cost with money put by.
    var year = data([])
    let cover = RegularCost(name: "Invented cover", cents: 12_000, everyMonths: 12, next: at("20-09-2026"),
                            matchKey: "INVENTED INSURER", added: at("01-06-2026"), alreadyPutByCents: 3_000)
    year.saveCost(cover)
    var stopped = year
    stopped.cancelCost(cover.id, on: now)
    func book(_ d: VaultData, _ date: Date) -> CostBook { d.costBook(now: date) }
    func first(_ d: VaultData) -> RegularCost { d.regularCosts[0] }
    let autumn = at("01-10-2026")
    check("a cancelled yearly cost: no date, set-aside, money to put by or overdue",
          total(year, now) == 1_000 && total(stopped, now) == 0
          && book(stopped, now).due(from: .distantPast, to: at("01-01-2028")).isEmpty
          && book(stopped, now).setAside(first(stopped), in: now) == 0
          && book(stopped, now).shouldBePutBy(first(stopped), asOf: now) == 0
          && !book(stopped, autumn).isOverdue(first(stopped)) && stopped.plan(now: now).usual.costLines.isEmpty)
    var future = year
    future.cancelCost(cover.id, on: at("01-08-2026"))
    check("cancelled before its date but later than today: counted until then, nothing set aside",
          total(future, now) == 1_000 && book(future, now).due(from: .distantPast, to: autumn).isEmpty
          && book(future, now).setAside(first(future), in: now) == 0)
    var back = stopped
    back.reactivateCost(cover.id, now: now)
    check("active again the same day is as before",
          total(back, now) == 1_000 && book(back, now).shouldBePutBy(first(back), asOf: now)
          == book(year, now).shouldBePutBy(cover, asOf: now)
          && book(back, now).setAside(first(back), in: now) == book(year, now).setAside(cover, in: now))
    var muchBack = stopped
    muchBack.reactivateCost(cover.id, now: autumn)
    check("active again after a date passed: it is not owed",
          !book(muchBack, autumn).isOverdue(first(muchBack))
          && book(muchBack, autumn).due(from: .distantPast, to: autumn).isEmpty
          && book(muchBack, autumn).nextDue(first(muchBack)) == cal.startOfDay(for: at("20-09-2027")))

    var monthly = data([row("05-05-2026", -2_000, "INVENTED CLUB", other)])
    let club = RegularCost(name: "Invented club", cents: 2_000, everyMonths: 1, next: at("05-04-2026"),
                           matchKey: "INVENTED CLUB", added: at("01-04-2026"))
    monthly.saveCost(club)
    var left = monthly
    left.cancelCost(club.id, on: at("01-06-2026"))
    check("dates before cancelling that were never paid stay owed, and payments stay matched",
          left.costBook(now: now).due(from: .distantPast, to: at("01-01-2027")).map(\.date)
          == [cal.startOfDay(for: at("05-04-2026"))]
          && left.costBook(now: now).isOverdue(left.regularCosts[0])
          && left.costBook(now: now).matchedIDs == monthly.costBook(now: now).matchedIDs)
    left.transactions.append(row("05-07-2026", -2_000, "INVENTED CLUB", other))
    check("a later charge of a cancelled cost needs him",
          left.lateCharges(now: at("06-07-2026")).map(\.costID) == [club.id])
    if let l = left.lateCharges(now: at("06-07-2026")).first { left.acceptLateCharge(l) }
    check("and can be accepted", left.lateCharges(now: at("06-07-2026")).isEmpty)

    // Cmd-Z.
    func undone(_ start: VaultData, _ change: (inout VaultData) -> Void) -> Bool {
        var history = UndoHistory()
        var d = start
        change(&d)
        history.record(before: start, after: d, by: .owner)
        func same() -> Bool { d.sections == start.sections && d.ignoredSubscriptions == start.ignoredSubscriptions }
        return !same() && history.undo(&d) && same()
    }
    check("cancel, active again, the interval, not regular and adding a cost can be undone",
          undone(plain) { $0.cancelSubscription("INVENTED APP", on: now) }
          && undone(cancelled) { $0.keepSubscription("INVENTED APP", now: now) }
          && undone(plain) { $0.setSubscriptionMonths("INVENTED APP", 3) }
          && undone(plain) { $0.markNotRegular("INVENTED APP") }
          && undone(year) { $0.cancelCost(cover.id, on: now) }
          && undone(stopped) { $0.reactivateCost(cover.id, now: autumn) }
          && undone(data([])) { $0.saveCost(cover) })

    // A vault in the shape before these fields.
    let json = """
    {"version":2,"accounts":[],"categories":[],"transactions":[],"rules":[],"goals":[],"holdings":[],"ignoredSubscriptions":[],
     "sections":{"regularCosts":{"cancellations":{"INVENTED APP":{"cancelledDate":800000000,"later":1}},
     "costs":[{"id":"00000000-0000-0000-0000-0000000000C1","name":"Gym","cents":3000,"everyMonths":1,"next":826000000,
     "kind":"essential","payer":"me","added":825000000,"later":2}]}}}
    """
    do {
        var was = try JSONDecoder().decode(VaultData.self, from: Data(json.utf8))
        let read = was.cancellation(of: "INVENTED APP")?.acceptedThrough == nil && was.regularCosts.first?.cancelledDate == nil
        let id = was.regularCosts[0].id
        was.cancelCost(id, on: now)
        let saved = try JSONEncoder().encode(was)
        let again = try JSONDecoder().decode(VaultData.self, from: saved)
        let text = String(decoding: saved, as: UTF8.self)
        check("cancel: an older vault opens and loses nothing",
              read && again.regularCosts.first?.cancelledDate == now && again.cancellation(of: "INVENTED APP") != nil
              && text.contains("\"later\":1") && text.contains("\"later\":2"))
    } catch { check("cancel: \(error.localizedDescription)", false) }
}
