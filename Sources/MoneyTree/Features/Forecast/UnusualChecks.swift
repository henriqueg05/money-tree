import Foundation
import MoneyCore

/// Unusual charges over invented rows with fixed dates.
func unusualChecks(_ check: (String, Bool) -> Void) {
    func at(_ s: String) -> Date { Statement.date(s)! }
    let account = Account(name: "Invented", kind: .current), other = Account(name: "Other", kind: .cash)
    let now = at("30-06-2026")
    func row(_ date: String, _ cents: Int, _ text: String = "INVENTED SHOP", pending: Bool = false,
             account id: UUID? = nil) -> Transaction {
        Transaction(accountID: id ?? account.id, date: at(date), text: text, cents: cents, pending: pending)
    }
    func data(_ rows: [Transaction]) -> VaultData {
        var d = VaultData()
        d.accounts = [account, other]
        d.transactions = rows
        return d
    }
    func found(_ rows: [Transaction]) -> [Unusual] { data(rows).unusual(now: now) }
    func reopened(_ d: VaultData) -> VaultData? {
        try? JSONDecoder().decode(VaultData.self, from: JSONEncoder().encode(d))
    }

    // Large.
    let usual = [row("01-02-2026", -1_000), row("01-03-2026", -1_200), row("13-04-2026", -1_400)]
    let large = found(usual + [row("20-06-2026", -2_400)])
    check("a charge twice the usual is shown",
          large.map(\.cents) == [2_400] && large.map(\.kind) == [.large(usualCents: 1_200)])
    check("a charge under twice the usual is not", found(usual + [row("20-06-2026", -2_399)]).isEmpty)
    let small = [row("01-02-2026", -300), row("01-03-2026", -300), row("13-04-2026", -300)]
    check("a large charge is at least 10 euros above the usual",
          found(small + [row("20-06-2026", -1_299)]).isEmpty && found(small + [row("20-06-2026", -1_300)]).count == 1)
    check("a large charge needs three earlier ones", found(Array(usual.dropFirst()) + [row("20-06-2026", -9_000)]).isEmpty)
    check("a large charge is above every earlier one",
          found(usual + [row("20-05-2026", -9_000), row("20-06-2026", -9_000)]).isEmpty)
    check("a large charge older than 30 days is not shown", found(usual + [row("30-05-2026", -9_000)]).isEmpty)
    var moved = row("20-06-2026", -9_000)
    moved.isTransfer = true
    check("transfers, money in and pending rows are not large charges",
          found(usual + [moved, row("21-06-2026", 9_000), row("22-06-2026", -9_000, pending: true)]).isEmpty)

    var d = data(usual + [row("20-06-2026", -2_400)])
    let rows = d.transactions
    let accepted = d.acceptUnusual(d.unusual(now: now)[0])
    check("a large charge that is fine is gone, and no row is changed",
          accepted && d.unusual(now: now).isEmpty && d.transactions == rows)
    d.transactions.append(row("25-06-2026", -2_400))
    check("the accepted amount again is not flagged", d.unusual(now: now).allSatisfy { if case .large = $0.kind { false } else { true } })
    d.transactions.append(row("28-06-2026", -5_000))
    check("a charge above the accepted amount is flagged again", d.unusual(now: now).contains { $0.cents == 5_000 })

    // Double.
    let twice = [row("20-06-2026", -750), row("22-06-2026", -750)]
    let double = found(twice)
    check("the same amount two days apart is shown",
          double.map(\.cents) == [750] && double.map(\.kind) == [.double(first: at("20-06-2026"))])
    check("three days apart, or another amount, is not",
          found([row("20-06-2026", -750), row("23-06-2026", -750)]).isEmpty
          && found([row("20-06-2026", -750), row("21-06-2026", -751)]).isEmpty)
    check("two merchants are not one", found([row("20-06-2026", -750), row("20-06-2026", -750, "INVENTED OTHER")]).isEmpty)
    check("a merchant that has had such a pair before does it by habit",
          found([row("01-03-2026", -200), row("02-03-2026", -200)] + twice).isEmpty)
    var fineDouble = data(twice)
    fineDouble.acceptUnusual(double[0])
    fineDouble.transactions += [row("27-06-2026", -900, "INVENTED SHOP"), row("27-06-2026", -900, "INVENTED SHOP")]
    check("a double that is fine stays off for that merchant", fineDouble.unusual(now: now).isEmpty)

    // Missed. The charge was expected on 5 June.
    let gym = ["05-03-2026", "05-04-2026", "05-05-2026"].map { row($0, -3_000, "INVENTED GYM") }
    let later = row("10-06-2026", -100, "INVENTED SHOP")
    let missed = found(gym + [later])
    check("a regular charge that did not come is shown",
          missed.map(\.cents) == [3_000] && missed.map(\.kind) == [.missed] && missed.map(\.date) == [at("05-06-2026")])
    check("without later rows in its account it is not",
          found(gym).isEmpty && found(gym + [row("09-06-2026", -100)]).isEmpty
          && found(gym + [row("20-06-2026", -100, account: other.id)]).isEmpty)
    check("a pending charge is enough for it to have come",
          found(gym + [later, row("04-06-2026", -3_000, "INVENTED GYM", pending: true)]).isEmpty)
    check("it is not missed for the first 5 days",
          data(gym + [later]).unusual(now: at("10-06-2026")).isEmpty
          && data(gym + [later]).unusual(now: at("11-06-2026")).count == 1)
    let weekly = ["25-05-2026", "01-06-2026", "08-06-2026"].map { row($0, -500, "INVENTED BOX") }
    check("a weekly charge can be missed", found(weekly + [row("22-06-2026", -100)]).map(\.kind) == [.missed])
    var fineMissed = data(gym + [later])
    fineMissed.acceptUnusual(missed[0])
    check("a missed charge that is fine stays off for that merchant", fineMissed.unusual(now: now).isEmpty)

    // What is stored.
    let opened = reopened(fineMissed)
    check("what is fine is still so after saving",
          opened?.sections.contains("unusual") == true && opened?.unusual(now: now).isEmpty == true
          && reopened(d)?.sections.raw(for: "unusual") == d.sections.raw(for: "unusual"))
    var unreadable = data(twice)
    try? unreadable.sections.set("invented nonsense", for: "unusual")
    let stored = unreadable.sections.raw(for: "unusual")
    let wrote = unreadable.acceptUnusual(double[0])
    check("choices that cannot be read are left as they are",
          stored != nil && !wrote && unreadable.sections.raw(for: "unusual") == stored && unreadable.unusual(now: now).isEmpty)

    check("the newest is first", found(gym + twice).map(\.date) == [at("22-06-2026"), at("05-06-2026")])
    check("the card keeps room for one line, and for no more than four",
          UnusualText.room(needs: 0, copyDue: false) == 4 && UnusualText.room(needs: 2, copyDue: true) == 1
          && UnusualText.room(needs: 4, copyDue: true) == 1 && UnusualText.room(needs: 1, copyDue: false) == 3)
}
