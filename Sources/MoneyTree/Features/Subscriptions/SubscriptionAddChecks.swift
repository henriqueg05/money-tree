import Foundation
import MoneyCore

/// Adding a subscription by hand, with invented rows and fixed dates.
func subscriptionAddChecks(_ check: (String, Bool) -> Void) {
    func at(_ s: String) -> Date { Statement.date(s)! }
    let now = at("15-06-2026"), after = at("21-06-2026")
    let cal = Calendar.current
    let bank = Account(name: "Invented", kind: .current, openingCents: 1_000_000)
    let label = MoneyCore.Category("Apps and such", "repeat", role: .subscriptions)
    let other = MoneyCore.Category("Leisure", "ticket")
    func row(_ date: String, _ category: MoneyCore.Category? = other) -> Transaction {
        Transaction(accountID: bank.id, date: at(date), text: "INVENTED APP", cents: -900, categoryID: category?.id)
    }
    func data(_ rows: [Transaction]) -> VaultData {
        var d = VaultData()
        d.accounts = [bank]
        d.categories = [label, other]
        d.transactions = rows
        return d
    }
    /// Daily other spending, so that there is a forecast and three complete months.
    let daily = (1...120).map { n in
        Transaction(accountID: bank.id, date: cal.date(byAdding: .day, value: -n, to: now)!,
                    text: "INVENTED SHOP \(n)", cents: -100, categoryID: other.id)
    }
    let dates = ["20-02-2026", "20-03-2026", "20-04-2026", "20-05-2026"]
    func total(_ d: VaultData, _ date: Date) -> Int { d.regularItems(now: date).reduce(0) { $0 + $1.myMonthlyCents(now: date) } }
    func costs(_ d: VaultData) -> Int { d.regularItems(now: now).count }
    func drop(_ d: VaultData) -> Int? { d.forecast(now: now).map { $0.startCents - $0.days.last!.cents } }
    func usual(_ d: VaultData) -> Int { d.planUsual(now: now).lines.reduce(0) { $0 + $1.cents } }
    func draft(_ merchant: String? = "INVENTED APP", name: String = "Invented app") -> CostDraft {
        CostDraft(name: name, cents: 900, date: at("20-06-2026"), matchKey: merchant)
    }
    @discardableResult
    func add(_ d: inout VaultData, _ draft: CostDraft, payment: UUID? = nil) -> Bool {
        d.addSubscription(draft.subscription(in: d, now: now), payment: payment, now: now)
    }

    var byHand = data(daily)
    add(&byHand, draft())
    var charged = byHand
    charged.transactions.append(row("20-06-2026"))
    let book = charged.costBook(now: after)
    check("subscription added by hand: saved with its merchant and label, and a later charge pays it",
          byHand.regularCosts.map(\.matchKey) == ["INVENTED APP"] && byHand.regularCosts.first?.categoryID == label.id
          && book.matchedIDs == [charged.transactions.last!.id]
          && book.nextDue(charged.regularCosts[0]) == cal.startOfDay(for: at("20-07-2026"))
          && total(charged, after) == 900 && charged.regularItems(now: after).count == 1)

    for (how, category) in [("by label", label), ("by steady charges", other)] {
        let listed = data(daily + dates.map { row($0, category) })
        var added = listed
        add(&added, draft())
        var bare = added
        bare.transactions = daily
        check("subscription listed \(how): adding it leaves one entry, counted once in total, plan and forecast",
              costs(listed) == 1 && costs(added) == 1 && added.subscriptions(now: now).count <= 1
              && total(added, now) == 900 && usual(added) == usual(bare)
              && added.plan(now: now).usual.costLines == bare.plan(now: now).usual.costLines
              && drop(added) != nil && drop(added) == drop(bare))
    }

    var twice = byHand
    var second = draft(name: "Invented app again")
    second.cents = 1_100
    add(&twice, second)
    add(&twice, draft(nil, name: "Invented app again"))
    check("subscription added again for the same merchant: the cost is changed, not doubled",
          twice.regularCosts.map(\.id) == byHand.regularCosts.map(\.id) && twice.regularCosts.first?.cents == 900
          && twice.regularCosts.first?.matchKey == "INVENTED APP" && twice.regularCosts.first?.otherKeys == nil)

    var gone = data(dates.map { row($0, label) })
    gone.cancelSubscription("INVENTED APP", on: at("01-06-2026"))
    gone.markNotRegular("INVENTED APP")
    add(&gone, draft())
    var stopped = byHand
    stopped.cancelCost(stopped.regularCosts[0].id, on: at("01-06-2026"))
    add(&stopped, draft())
    check("subscription added after cancelling or Not regular is active again",
          gone.cancellation(of: "INVENTED APP") == nil && gone.ignoredSubscriptions.isEmpty && total(gone, now) == 900
          && stopped.regularCosts.map(\.cancelledDate) == [nil] && total(stopped, now) == 900)

    // From a payment: the label and the cost in one change, taken back together.
    let paid = row("20-05-2026", nil), earlier = row("20-04-2026", nil)
    let start = data([earlier, paid])
    let filled = CostDraft.subscription(from: paid, name: "Invented app", in: start, now: now)
    var fromRow = start
    var history = UndoHistory()
    add(&fromRow, filled, payment: paid.id)
    history.record(before: start, after: fromRow, by: .owner)
    check("subscription from a payment: filled from it, with the label and the cost both there",
          filled.name == "Invented app" && filled.cents == 900 && filled.matchKey == "INVENTED APP"
          && filled.date == cal.startOfDay(for: at("20-06-2026")) && fromRow.regularCosts.count == 1
          && fromRow.transactions.map(\.categoryID) == [label.id, label.id] && costs(fromRow) == 1)
    let undone = history.undo(&fromRow)
    check("subscription from a payment: one undo takes back the label, the rule and the cost",
          undone && fromRow.regularCosts.isEmpty && fromRow.transactions == start.transactions && fromRow.rules == start.rules)
    var solo = start
    solo.addSubscription(filled.subscription(in: start, now: now), payment: paid.id, others: false, now: now)
    check("subscription from a payment, others off: only that payment gets the label and no rule is added",
          solo.transactions.map(\.categoryID) == [nil, label.id] && solo.rules == start.rules && costs(solo) == 1)

    // A vault in today's shape.
    let json = """
    {"version":2,"accounts":[],"categories":[],"transactions":[],"rules":[],"goals":[],"holdings":[],"ignoredSubscriptions":[],
     "sections":{"regularCosts":{"costs":[{"id":"00000000-0000-0000-0000-0000000000C2","name":"Gym","cents":3000,
     "everyMonths":1,"next":826000000,"kind":"essential","payer":"me","added":825000000,"later":2}]}}}
    """
    do {
        var was = try JSONDecoder().decode(VaultData.self, from: Data(json.utf8))
        add(&was, draft())
        let saved = try JSONEncoder().encode(was)
        let again = try JSONDecoder().decode(VaultData.self, from: saved)
        check("subscription: a vault of today's shape opens, takes one and loses nothing",
              again.regularCosts.map(\.name) == ["Gym", "Invented app"]
              && String(decoding: saved, as: UTF8.self).contains("\"later\":2"))
    } catch { check("subscription: \(error.localizedDescription)", false) }
}
