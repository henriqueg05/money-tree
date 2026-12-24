import Foundation
import MoneyCore

// Self-tests for the starting balance, all with invented rows.

func balanceChecks(_ check: (String, Bool) -> Void) {
    let a = Account(name: "A", kind: .current), b = Account(name: "B", kind: .savings, openingCents: 700)
    func row(_ account: Account, _ date: String, _ text: String, _ cents: Int, hour: Int = 12) -> Transaction {
        let day = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Statement.date(date)!)!
        return Transaction(accountID: account.id, date: day, text: text, cents: cents)
    }
    var d = VaultData(); d.accounts = [a, b]
    // Another account has older rows, which must not count for this one.
    d.merge([row(a, "05-11-2026", "INVENTADA UM", -1_000), row(a, "20-11-2026", "INVENTADA DOIS", 2_550),
             row(b, "01-01-2020", "INVENTADA B", 300)])
    d.accounts[0].openingCents = d.openingCents(for: a.id, balanceNow: 10_001)
    let below = d.openingCents(for: a.id, balanceNow: -5_000)
    check("starting balance from today's", d.accounts[0].openingCents == 8_451 && d.balance(d.accounts[0]) == 10_001 && below == -6_550)

    let file = [row(a, "03-03-2024", "ANTIGA UM", -4_321), row(a, "04-11-2026", "ANTIGA DOIS", 999),
                row(a, "05-11-2026", "INVENTADA UM", -1_000), row(a, "05-11-2026", "MESMO DIA", -200, hour: 1),
                row(a, "01-12-2026", "NOVA", -77)]
    let older = d.olderRows(in: file, account: a.id)
    check("older history takes the new rows of the first day with it", older.count == 3 && older.cents == -3_522)
    let sameDay = d.olderRows(in: [row(a, "05-11-2026", "MESMO DIA", -200)], account: a.id)
    check("the first day alone is not older", sameDay.count == 0 && sameDay.cents == 0)

    var today = d
    let added = today.merge(file, into: a.id, keepingTodaysBalance: true)
    check("older history keeps today's balance", added.added == 4 && added.settled == 0 && today.balance(today.accounts[0]) == 10_001 - 77
          && today.accounts[0].openingCents == 8_451 + 3_522 && today.accounts[1] == d.accounts[1])
    let once = today.accounts, again = today.merge(file, into: a.id, keepingTodaysBalance: true)
    check("older history twice changes nothing", again.added == 0 && today.accounts == once && today.balance(once[0]) == 9_924)

    var start = d
    start.merge(file, into: a.id, keepingTodaysBalance: false)
    check("or keeps the starting balance", start.accounts[0].openingCents == 8_451 && start.balance(start.accounts[0]) == 9_924 - 3_522)

    var empty = VaultData(); empty.accounts = [a, b]
    empty.merge([row(b, "01-12-2026", "INVENTADA B", 300)])
    let none = empty.olderRows(in: file, account: a.id)
    empty.merge(file, into: a.id, keepingTodaysBalance: true)
    check("an empty account is never offset", none.count == 0 && empty.accounts[0].openingCents == 0 && empty.accounts[1].openingCents == 700)
}
