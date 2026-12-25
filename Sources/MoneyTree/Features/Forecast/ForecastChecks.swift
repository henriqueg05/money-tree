import Foundation
import MoneyCore

/// The forecast over invented rows with a fixed today, 15 June 2026.
func forecastChecks(_ check: (String, Bool) -> Void) {
    let cal = Calendar.current
    func at(_ s: String) -> Date { Statement.date(s)! }
    let now = at("15-06-2026")
    func ago(_ n: Int, from: Date? = nil) -> Date { cal.date(byAdding: .day, value: -n, to: from ?? now)! }
    let bank = Account(name: "Invented", kind: .current, openingCents: 1_000_000)
    let cash = Account(name: "Coins", kind: .cash, openingCents: 500)
    let savings = Account(name: "Aside", kind: .savings, openingCents: 7_000)
    let card = Account(name: "Plastic", kind: .card)
    func row(_ date: Date, _ cents: Int, _ text: String = "INVENTED SHOP", account: Account? = nil,
             pending: Bool = false) -> Transaction {
        Transaction(accountID: (account ?? bank).id, date: date, text: text, cents: cents, pending: pending)
    }
    func data(_ rows: [Transaction]) -> VaultData {
        var d = VaultData()
        d.accounts = [bank, cash, savings, card]
        d.transactions = rows
        return d
    }
    /// One small old row: enough history, and no usual spending, being the largest day of its weekday.
    let old = row(ago(60), -100), recent = row(ago(1), 0)
    /// What the line moves by on a day, against the day before.
    func steps(_ f: Forecast?) -> [Date: Int] {
        guard let f else { return [:] }
        var before = f.startCents, out: [Date: Int] = [:]
        for d in f.days {
            if d.cents != before { out[d.date] = d.cents - before }
            before = d.cents
        }
        return out
    }
    func made(_ rows: [Transaction]) -> Forecast? { data([old, recent] + rows).forecast(now: now) }

    let plain = made([row(ago(2), -200, account: savings), row(ago(2), -300, account: card),
                      row(ago(2), -40, account: cash, pending: true)])
    check("the forecast starts from current accounts and cash, pending rows included",
          plain?.startCents == 1_000_000 + 500 - 100 - 40)
    check("it runs from tomorrow to the last day of next month",
          plain?.days.count == 46 && plain?.days.first?.date == at("16-06-2026") && plain?.days.last?.date == at("31-07-2026"))
    check("under 28 days of history there is no forecast",
          data([row(ago(27), -100), recent]).forecast(now: now) == nil
          && data([row(ago(28), -100), recent]).forecast(now: now) != nil
          && data([row(ago(60), -100, account: card)]).forecast(now: now) == nil)

    func gym(_ dates: [String], account: Account? = nil) -> [Transaction] {
        dates.map { row(at($0), -3_000, "INVENTED GYM", account: account) }
    }
    let monthly = gym(["10-03-2026", "10-04-2026", "10-05-2026", "10-06-2026"])
    check("a regular charge is taken on its next date", steps(made(monthly)) == [at("10-07-2026"): -3_000])
    let weekly = ["25-05-2026", "01-06-2026", "08-06-2026"].map { row(at($0), -500, "INVENTED BOX") }
    let boxes = steps(made(weekly))
    check("every occurrence in range is taken, one due today counting tomorrow",
          boxes.count == 7 && boxes[at("16-06-2026")] == -500 && boxes[at("22-06-2026")] == -500
          && boxes[at("27-07-2026")] == -500)
    let late = gym(["08-03-2026", "08-04-2026", "08-05-2026"])
    check("an overdue charge counts tomorrow",
          steps(made(late)) == [at("16-06-2026"): -3_000, at("08-07-2026"): -3_000])
    check("a pending charge shows that it was paid",
          steps(made(late + [row(at("09-06-2026"), -3_000, "INVENTED GYM", pending: true)])) == [at("08-07-2026"): -3_000])
    check("a charge on a card is not taken from these accounts",
          steps(made(gym(["10-04-2026", "10-05-2026", "10-06-2026"], account: card))).isEmpty)

    func pay(_ dates: [String], _ cents: [Int]) -> [Transaction] {
        zip(dates, cents).map { row(at($0), $1, "INVENTED PAY") }
    }
    let salary = pay(["01-04-2026", "01-05-2026", "01-06-2026"], [70_000, 90_000, 80_000])
    check("regular income comes on the next monthly dates, at its middle amount",
          steps(made(salary)) == [at("01-07-2026"): 80_000])
    check("two payments, or a last one over 40 days old, are not regular income",
          steps(made(Array(salary.dropFirst()))).isEmpty
          && steps(made(pay(["01-02-2026", "01-03-2026", "01-04-2026"], [70_000, 70_000, 70_000]))).isEmpty)
    var moved = salary
    for i in moved.indices { moved[i].isTransfer = true }
    check("a transfer is not income", steps(made(moved)).isEmpty)

    /// The same spending every day, from `from` days back to `to`.
    func every(_ cents: Int, _ from: Int, _ to: Int = 1) -> [Transaction] {
        (to...from).map { row(ago($0), -cents) }
    }
    let steady = data(every(1_000, 35)).forecast(now: now)
    check("usual spending is taken for each day", steps(steady).count == 46 && Set(steps(steady).values) == [-1_000])
    check("steady spending has no band", steady?.days.allSatisfy { $0.low == $0.cents && $0.high == $0.cents } == true)
    let spike = data(every(1_000, 35) + [row(ago(7), -9_000)]).forecast(now: now)
    check("the largest day of each weekday is left out", Set(steps(spike).values) == [-1_000])
    let widths = spike?.days.map { $0.high - $0.low } ?? []
    check("uneven spending gives a band that only widens",
          (widths.first ?? 0) > 0 && zip(widths, widths.dropFirst()).allSatisfy { $0 <= $1 } && widths.last! > widths.first!)
    check("only the last 90 days count",
          Set(steps(data(every(1_000, 90) + every(5_000, 130, 91)).forecast(now: now)).values) == [-1_000])
    check("days after the newest imported row are not days without spending",
          Set(steps(data(every(1_000, 90, 40) + [row(ago(1), 0, account: cash)]).forecast(now: now)).values) == [-1_000])
    check("nor are the days of a month without rows",
          Set(steps(data(every(1_000, 100, 76) + every(1_000, 45)).forecast(now: now)).values) == [-1_000])
    var aside = every(400, 35)
    for i in aside.indices { aside[i].isTransfer = true }
    check("transfers are not usual spending",
          Set(steps(data(every(1_000, 35) + aside).forecast(now: now)).values) == [-1_000])
    let both = steps(data(every(1_000, 100) + monthly).forecast(now: now))
    check("a regular charge is not usual spending as well",
          both[at("10-07-2026")] == -4_000 && both[at("09-07-2026")] == -1_000)

    func with(_ cost: RegularCost, _ rows: [Transaction]) -> VaultData {
        var d = data([old, recent] + rows)
        d.saveCost(cost)
        return d
    }
    func gymCost(_ payer: RegularCost.Payer = .me) -> RegularCost {
        RegularCost(name: "Invented gym", cents: 3_000, everyMonths: 1, next: at("10-03-2026"), paidBy: payer,
                    added: at("01-03-2026"))
    }
    let onceSteps = steps(with(gymCost(), every(1_000, 100) + monthly).forecast(now: now))
    check("a cost, its subscription and its payments count once",
          onceSteps[at("10-07-2026")] == -4_000 && onceSteps[at("09-07-2026")] == -1_000
          && steps(with(gymCost(), monthly).forecast(now: now)) == [at("10-07-2026"): -3_000]
          && with(gymCost(), monthly).afterNextCharges(now: now) == 1_000_000 + 500 - 100 - 12_000 - 3_000)
    let insurer = RegularCost(name: "Invented insurer", cents: 10_000, everyMonths: 12, next: at("20-06-2026"),
                              added: at("01-01-2026"))
    check("a cost comes off on its date, and not again once paid",
          steps(with(insurer, []).forecast(now: now)) == [at("20-06-2026"): -10_000]
          && steps(with(insurer, [row(at("12-06-2026"), -10_000, "INVENTED INSURER")]).forecast(now: now)).isEmpty)
    var unpaid = insurer
    unpaid.next = at("01-06-2026")
    check("an overdue cost counts tomorrow", steps(with(unpaid, []).forecast(now: now)) == [at("16-06-2026"): -10_000])
    check("a cost the family pays is not charged, nor its subscription",
          steps(with(gymCost(.family), monthly).forecast(now: now)).isEmpty
          && with(gymCost(.family), monthly).afterNextCharges(now: now) == 1_000_000 + 500 - 100 - 12_000)

    let dip = made(salary + gym(["20-03-2026", "20-04-2026", "20-05-2026"]))
    check("the lowest point is the lowest day of the line",
          dip?.lowest.date == at("20-06-2026") && dip?.lowest.cents == dip.map { $0.startCents - 3_000 })

    if let base = made(salary) {
        let planned = base.adding(PlannedExpense(date: at("20-06-2026"), cents: 2_000))
        check("a planned expense moves the line from its day on",
              zip(base.days, planned.days).allSatisfy { a, b in
                  a.date == b.date && a.cents - b.cents == (a.date < at("20-06-2026") ? 0 : 2_000)
                  && b.low - a.low == b.cents - a.cents && b.high - a.high == b.cents - a.cents })
        check("a planned expense after the end changes nothing",
              base.adding(PlannedExpense(date: at("01-09-2026"), cents: 2_000)).days == base.days)
        let text = ForecastText.planned(PlannedExpense(date: at("20-06-2026"), cents: 2_000), with: planned, without: base,
                                        money: { _ in "hidden" })
        check("the what-if sentence writes its amounts through money",
              text.components(separatedBy: "hidden").count == 4 && !text.contains("€"))
    } else {
        check("a forecast for the planned expense", false)
    }

    // May against what the rows up to 30 April would have said.
    let daily = (0...91).map { row(ago($0, from: at("31-05-2026")), -1_000) }
    let surprise = row(at("10-05-2026"), -5_000)
    let back = data(daily + [surprise, row(at("02-06-2026"), -70_000)]).forecastBacktest(now: now)
    check("last month is compared with a forecast from the rows before it",
          back?.month == cal.dateInterval(of: .month, for: at("15-05-2026"))?.start && back?.endDifference == -5_000
          && back?.largestDifference == -5_000 && back?.largestDate == at("10-05-2026"))
    check("with too little before last month, or rows that stop early, there is no comparison",
          data(daily.filter { $0.date >= at("20-04-2026") }).forecastBacktest(now: now) == nil
          && data(daily.filter { $0.date <= at("10-05-2026") }).forecastBacktest(now: now) == nil)
}
