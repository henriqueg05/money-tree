import Foundation
import MoneyCore

/// Finding regular charges in the demo's invented rows.
func subscriptionsChecks(_ check: (String, Bool) -> Void) {
    let demo = Demo.make(now: Statement.date("23-12-2026")!)
    let subs = demo.subscriptions(now: Statement.date("23-12-2026")!)
    check("finds Spotify and its price rise", subs.contains { $0.key == "SPOTIFY" && $0.priceRise })
    check("supermarkets are not subscriptions", !subs.contains { $0.key.contains("LIDL") || $0.key.contains("DOCE") || $0.key.contains("CONTINENTE") })
    check("cancelled ones disappear", demo.subscriptions(now: Statement.date("23-06-2027")!).isEmpty)
    labelledChecks(check)
}

/// What the owner labels Subscriptions, with invented rows and fixed dates.
private func labelledChecks(_ check: (String, Bool) -> Void) {
    func at(_ s: String) -> Date { Statement.date(s)! }
    let now = at("15-06-2026")
    let bank = Account(name: "Invented", kind: .current, openingCents: 100_000)
    let label = MoneyCore.Category("Apps and such", "repeat", role: .subscriptions)
    let other = MoneyCore.Category("Leisure", "ticket")
    func row(_ date: String, _ cents: Int, _ text: String = "INVENTED APP", _ category: MoneyCore.Category? = label,
             pending: Bool = false) -> Transaction {
        Transaction(accountID: bank.id, date: at(date), text: text, cents: cents, categoryID: category?.id, pending: pending)
    }
    func data(_ rows: [Transaction]) -> VaultData {
        var d = VaultData()
        d.accounts = [bank]
        d.categories = [label, other]
        d.transactions = rows
        return d
    }
    func listed(_ d: VaultData, at date: Date = at("15-06-2026")) -> [Subscription] { d.subscriptions(now: date) }
    func total(_ d: VaultData, at date: Date = at("15-06-2026")) -> Int {
        d.regularItems(now: date).reduce(0) { $0 + $1.myMonthlyCents(now: date) }
    }

    var one = data([row("01-06-2026", -500)])
    check("one labelled payment is listed, monthly and assumed",
          listed(one).map(\.cents) == [500] && listed(one).first?.days == 30 && listed(one).first?.assumed == true
          && listed(one).first?.next == at("01-07-2026") && total(one) == 500)
    one.transactions[0].categoryID = other.id
    check("without the label it is gone", one.regularItems(now: now).isEmpty)
    one.transactions[0].categoryID = label.id
    one.categories[0].name = "Renamed"
    check("a renamed category still counts", listed(one).map(\.key) == ["INVENTED APP"])

    let mixed = data([row("03-06-2026", -900), row("10-06-2026", -4_000, "INVENTED APP", other),
                      row("12-06-2026", -700, "INVENTED APP", nil), row("14-06-2026", 900)])
    check("only the labelled money out is used",
          listed(mixed).map(\.cents) == [900] && listed(mixed).first?.last == at("03-06-2026"))
    var moving = row("01-06-2026", -500)
    moving.isTransfer = true
    check("pending payments count, transfers do not",
          listed(data([row("10-06-2026", -300, pending: true)])).map(\.cents) == [300] && listed(data([moving])).isEmpty)

    func shown(_ dates: [String]) -> (Int, Bool) {
        let s = listed(data(dates.map { row($0, -500) })).first
        return (s?.days ?? 0, s?.assumed ?? true)
    }
    check("the dates show 3 months, 6 months and a year",
          shown(["10-12-2025", "10-03-2026", "10-06-2026"]) == (91, false)
          && shown(["10-06-2025", "10-12-2025", "10-06-2026"]) == (182, false)
          && shown(["10-06-2025", "10-06-2026"]) == (365, false))
    check("uneven dates are assumed monthly, and two a week apart are not weekly",
          shown(["01-04-2026", "11-06-2026"]) == (30, true) && shown(["05-06-2026", "12-06-2026"]) == (30, true))

    var half = data([row("01-06-2026", -1_200)])
    half.setSubscriptionMonths("INVENTED APP", 6)
    let six = listed(half).first
    check("the chosen interval wins and counts from the latest charge",
          six?.days == 182 && six?.period == "Every 6 months" && six?.yearlyCents == 2_400 && six?.next == at("01-12-2026")
          && six?.assumed == false && six?.chosen == true && total(half) == 200
          && half.regularItems(now: now).first?.isAnnual == false)
    half.setSubscriptionMonths("INVENTED APP", 12)
    check("and it can be changed again", listed(half).first?.yearlyCents == 1_200 && total(half) == 100
          && half.regularItems(now: now).first?.isAnnual == true && !half.setSubscriptionMonths("INVENTED APP", 5))

    var stopped = data([row("01-04-2026", -500)])
    let item = stopped.regularItems(now: now)
    check("a charge that stopped is listed but not counted",
          item.count == 1 && total(stopped) == 0 && listed(stopped).isEmpty
          && stopped.allSubscriptions(now: now).first?.lapsed == true
          && stopped.afterNextCharges(now: now) == 100_000 - 500 && stopped.unusual(now: now).isEmpty
          && stopped.costSuggestions(now: now).isEmpty)
    stopped.keepSubscription("INVENTED APP", now: now)
    check("still active counts it again, from a date ahead",
          total(stopped) == 500 && listed(stopped).first?.next == at("01-07-2026")
          && listed(stopped, at: at("30-07-2026")).count == 1 && listed(stopped, at: at("02-08-2026")).isEmpty)
    stopped.cancelSubscription("INVENTED APP", on: now)
    check("cancelled stores the day and stops it counting",
          total(stopped) == 0 && stopped.cancellation(of: "INVENTED APP")?.cancelledDate == now
          && stopped.cancellation(of: "INVENTED APP")?.paidUntil == nil)
    stopped.keepSubscription("INVENTED APP", now: now)
    check("still active takes a cancellation back", total(stopped) == 500 && stopped.cancellation(of: "INVENTED APP") == nil)

    // "Not regular" before the label: the label brings it back.
    var later = data([row("01-06-2026", -500, "INVENTED APP", other)])
    later.markNotRegular("INVENTED APP")
    let unmarked = later
    later.transactions[0].categoryID = label.id
    check("marked not regular, then labelled, comes back", listed(later).count == 1 && later.notRegular(now: now).isEmpty)
    var old = data([row("01-06-2026", -500, "INVENTED APP", other)])
    old.ignoredSubscriptions = ["INVENTED APP"]
    check("an older mark is remembered before the label", old.noteUnlabelledIgnores() && !old.noteUnlabelledIgnores())
    old.transactions[0].categoryID = label.id
    check("and it comes back too", listed(old).count == 1)

    var both = data([row("01-06-2026", -500)])
    both.ignoredSubscriptions = ["INVENTED APP"]
    both.noteUnlabelledIgnores()
    check("a mark with the label already there is offered back",
          listed(both).isEmpty && both.notRegular(now: now).map(\.key) == ["INVENTED APP"]
          && both.costSuggestions(now: now).isEmpty)
    both.bringBackSubscription("INVENTED APP")
    check("bring back lists it", listed(both).count == 1 && both.notRegular(now: now).isEmpty && both.ignoredSubscriptions.isEmpty)
    both.markNotRegular("INVENTED APP")
    check("not regular on a labelled one moves it to bring back",
          listed(both).isEmpty && both.notRegular(now: now).count == 1)

    // Undo takes back the label; the mark and the settings stay.
    var history = UndoHistory()
    var undone = unmarked
    var before = undone
    undone.transactions[0].categoryID = label.id
    history.record(before: before, after: undone, by: .owner)
    check("undo of a label takes the merchant out again",
          history.undo(&undone) && undone.regularItems(now: now).isEmpty && undone.ignoredSubscriptions == ["INVENTED APP"])
    before = undone
    undone.transactions[0].categoryID = label.id
    check("and labelling again brings it back", listed(undone).count == 1)
    for change: (inout VaultData) -> Void in [{ $0.setSubscriptionMonths("INVENTED APP", 3) }, { $0.keepSubscription("INVENTED APP") },
                                              { $0.cancelSubscription("INVENTED APP") }, { $0.markNotRegular("INVENTED APP") },
                                              { $0.bringBackSubscription("INVENTED APP") }] {
        before = undone
        change(&undone)
        history.record(before: before, after: undone, by: .owner)
    }
    var steps = 0
    while history.undo(&undone) { steps += 1 }
    check("each subscription setting is an undo step", steps == 5 && undone.cancellation(of: "INVENTED APP") == nil
          && listed(undone).map(\.days) == [30])
    cancelChecks(check)

    // One entry each: labelled and covered by a cost, labelled, steady.
    let steadyRows = ["10-03-2026", "10-04-2026", "10-05-2026", "10-06-2026"].map { row($0, -3_000, "INVENTED GYM", other) }
    let appRows = ["05-04-2026", "05-05-2026", "05-06-2026"].map { row($0, -700) }
    var all = data(steadyRows + appRows + [row("08-06-2026", -900, "INVENTED FILMS")])
    all.saveCost(RegularCost(name: "Invented films", cents: 900, everyMonths: 1, next: at("08-06-2026"),
                             matchKey: "INVENTED FILMS", added: at("01-06-2026")))
    check("each merchant is listed and counted once",
          all.regularItems(now: now).map(\.name).sorted() == ["Invented App", "Invented Gym", "Invented films"]
          && total(all) == 4_600 && all.costSuggestions(now: now).isEmpty
          && all.afterNextCharges(now: now) == all.balance(bank) - 900 - 700 - 3_000)
    var unlabelled = all
    for i in unlabelled.transactions.indices where unlabelled.transactions[i].text == "INVENTED APP" {
        unlabelled.transactions[i].categoryID = other.id
    }
    let labelledFit = all.plan(now: now).fit, steadyFit = unlabelled.plan(now: now).fit
    check("the plan's need is the same with the label as with the steady charge alone",
          labelledFit.essentialNeedCents == steadyFit.essentialNeedCents)

    // The forecast takes the subscription once, and other purchases there stay everyday spending.
    let daily = (1...90).map { n in
        Transaction(accountID: bank.id, date: Calendar.current.date(byAdding: .day, value: -n, to: now)!,
                    text: "INVENTED APP", cents: -100, categoryID: other.id)
    }
    let line = data(daily + appRows).forecast(now: now)
    let drop = line.map { f in f.startCents - f.days[29].cents }
    check("the forecast counts the charge once and the other purchases as spending", drop == 30 * 100 + 700)

    // A vault from before these fields.
    let json = """
    {"version":2,"accounts":[],"categories":[],"transactions":[],"rules":[],"goals":[],"holdings":[],
     "ignoredSubscriptions":["INVENTED GYM"],
     "sections":{"regularCosts":{"dismissed":["INVENTED CLUB"],"later":7,"costs":[{"id":"00000000-0000-0000-0000-0000000000C1",
     "name":"Gym","cents":3000,"everyMonths":1,"next":826000000,"kind":"essential","payer":"me","added":825000000}]}}}
    """
    do {
        var was = try JSONDecoder().decode(VaultData.self, from: Data(json.utf8))
        was.setSubscriptionMonths("INVENTED APP", 3)
        was.keepSubscription("INVENTED APP", now: now)
        was.noteUnlabelledIgnores()
        let saved = try JSONEncoder().encode(was)
        let again = try JSONDecoder().decode(VaultData.self, from: saved)
        check("a section without the new fields opens and loses nothing",
              again.regularCosts.map(\.name) == ["Gym"] && again.dismissedCosts == ["INVENTED CLUB"]
              && again.ignoredSubscriptions == ["INVENTED GYM"]
              && String(decoding: saved, as: UTF8.self).contains("\"later\":7"))
    } catch { check("subscriptions: \(error.localizedDescription)", false) }
}
