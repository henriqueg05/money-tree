import Foundation
import MoneyCore

/// What the form of a regular cost saves, with invented costs and a fixed calendar.
func costDraftChecks(_ check: (String, Bool) -> Void) {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Europe/Lisbon")!
    func day(_ y: Int, _ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d))! }
    let now = day(2027, 3, 15)

    var cost = RegularCost(name: "Invented cover", cents: 12_000, everyMonths: 12, next: day(2027, 5, 20), added: day(2027, 1, 1))
    cost.paidThrough = day(2026, 5, 20)
    var draft = CostDraft(cost, due: day(2027, 5, 20))
    check("saving a cost unchanged changes nothing", draft.cost(now: now, calendar: cal) == cost)
    draft.date = day(2027, 5, 25)
    let moved = draft.cost(now: now, calendar: cal)
    check("another day of the same month keeps the cost's count",
          moved.next == day(2027, 5, 25) && moved.added == cost.added && moved.paidThrough == day(2026, 5, 31))
    draft.date = day(2027, 7, 1)
    let later = draft.cost(now: now, calendar: cal)
    var data = VaultData()
    data.saveCost(cost)
    let held = data.costBook(now: now, calendar: cal).shouldBePutBy(cost, asOf: now)
    check("another month starts again and keeps what was put by",
          later.next == day(2027, 7, 1) && later.added == now && later.paidThrough == nil && held > 0
          && later.alreadyPutByCents == held)

    let shared = RegularCost(name: "Invented net", cents: 3_000, everyMonths: 1, next: day(2027, 3, 1), paidBy: .shared, myPartCents: 1_000)
    check("a new real amount changes my part when only my part is paid",
          shared.taking(1_100).myCents == 1_100 && shared.taking(1_100).cents == 3_000
          && shared.taking(3_300).cents == 3_300 && shared.taking(3_300).myCents == 1_000)
}
