import BankShared
import Foundation
import MoneyCore

/// The bank helper's own checks, run inside the helper. Only `selfCheck` is called:
/// `oldItem` and `removeOldItem` touch the owner's real Keychain item.
func helperChecks(_ check: (String, Bool) -> Void) {
    final class Answer: @unchecked Sendable { var result: Result<[BankCheckLine], Error>? }
    let answer = Answer(), done = DispatchSemaphore(value: 0)
    Task.detached {
        do { answer.result = .success(try await BankClient(patience: 90).selfCheck()) }
        catch { answer.result = .failure(error) }
        done.signal()
    }
    guard done.wait(timeout: .now() + 100) == .success, let result = answer.result else {
        return check("helper: no reply", false)
    }
    switch result {
    case .success(let lines):
        check("helper: sent its checks", !lines.isEmpty)
        for line in lines { check("helper: \(line.name)", line.ok) }
    case .failure(let error):
        check("helper: \((error as? BankFailure)?.message ?? error.localizedDescription)", false)
    }
}

/// The rules for merging rows from the bank link, with invented data.
func bankChecks(_ check: (String, Bool) -> Void) {
    let a = Account(name: "A", kind: .current, openingCents: 10_000)
    func bank(_ date: String, _ cents: Int, _ text: String = "BANCO INVENTADO", ref: String? = nil, pending: Bool = false,
              mcc: String? = nil, after: Int? = nil) -> BankRow {
        BankRow(ref: ref, date: "2026-\(date)", text: text, cents: cents, pending: pending, mcc: mcc, balanceAfterCents: after)
    }
    func row(_ date: String, _ cents: Int, _ text: String = "FICHEIRO INVENTADO", pending: Bool = false) -> Transaction {
        Transaction(accountID: a.id, date: Statement.date("2026-\(date)")!, text: text, cents: cents, pending: pending)
    }
    func vault(_ rows: [Transaction] = []) -> VaultData {
        var d = VaultData.starter(); d.accounts = [a]; d.merge(rows); return d
    }
    @discardableResult
    func take(_ d: inout VaultData, _ rows: [BankRow]) -> (added: Int, settled: Int, asked: Int, gone: [Transaction]) {
        d.mergeBank(rows, into: a.id, keepingTodaysBalance: true)
    }
    func nothing(_ r: (added: Int, settled: Int, asked: Int, gone: [Transaction])) -> Bool {
        r.added == 0 && r.settled == 0 && r.asked == 0 && r.gone.isEmpty
    }
    func id(_ name: String, _ d: VaultData) -> UUID? { d.categories.first { $0.name == name }?.id }
    func questions(_ d: VaultData) -> [BankQuestion] { d.bank?.questions ?? [] }

    // A month imported by file, then fetched from the bank under other descriptions.
    var d = vault([row("11-02", -1_000), row("11-02", -1_000), row("11-10", -2_500), row("11-30", 90_000)])
    d.transactions[0].note = "a note"; d.transactions[2].categoryID = id("Leisure", d)
    let month = [bank("11-02", -1_000), bank("11-02", -1_000), bank("11-10", -2_500, mcc: "5411"), bank("11-30", 90_000, ref: "R9")]
    let balance = d.balance(a), labels = d.transactions.map(\.categoryID)
    let first = take(&d, month)
    check("a month imported by file adds nothing from the bank", nothing(first) && d.transactions.count == 4 && d.balance(a) == balance
          && d.transactions.allSatisfy { $0.bankRef != nil && $0.fromBank == nil })
    check("merging keeps text, category and note", d.transactions.map(\.categoryID) == labels && d.transactions[0].note == "a note"
          && d.transactions.allSatisfy { $0.text == "FICHEIRO INVENTADO" })
    check("fetching again adds nothing", nothing(take(&d, month)) && d.transactions.count == 4)

    d = vault()
    let coffees = [bank("12-01", -120, ref: "SAME"), bank("12-01", -120, ref: "SAME")]
    let two = take(&d, coffees)
    check("a repeated reference keeps both rows", two.added == 2 && nothing(take(&d, coffees)) && d.transactions.count == 2)
    let third = take(&d, coffees + [bank("12-01", -120, ref: "SAME")])
    check("references are counted one to one", third.added == 1 && d.transactions.count == 3)
    d = vault()
    take(&d, [bank("10-01", -5_000, ref: "RENT")])
    check("a reference used again a month later is a new row", take(&d, [bank("11-01", -5_000, ref: "RENT")]).added == 1)
    d = vault()
    let plain = [bank("12-01", -120), bank("12-01", -120)]
    check("two equal coffees stay two", take(&d, plain).added == 2 && nothing(take(&d, plain)) && d.transactions.allSatisfy { $0.fromBank == true })
    d = vault([row("12-01", -120)])
    check("one coffee on file and two at the bank give two", take(&d, plain).added == 1 && d.transactions.count == 2)
    d = vault()
    take(&d, [bank("12-01", -100, "TRF PT50 0000 0000 1234 5678 9015 4 X")])
    check("bank text hides long numbers", d.transactions.first?.text == "TRF •••154 X"
          && d.transactions.first?.bankRef?.contains("5678") == false)

    // Close but not certain.
    let near = [bank("12-04", -700, ref: "Q")]
    d = vault([row("12-01", -700)])
    let asked = take(&d, near)
    check("same amount within 3 days is asked, not decided", asked.added == 0 && asked.asked == 1 && d.transactions.count == 1
          && questions(d).first?.existing == d.transactions[0].id)
    check("the same question is not asked twice", nothing(take(&d, near)) && questions(d).count == 1)
    let other = take(&d, near + [bank("12-03", -700, ref: "Q2")])
    check("a row under question is not asked about again", other.asked == 0 && other.added == 1 && questions(d).count == 1)
    d = vault([row("12-01", -700)])
    check("four days apart is a new row", take(&d, [bank("12-05", -700)]).added == 1)
    d = vault([row("12-01", -700)]); d.transactions[0].note = "a note"; take(&d, near)
    d.answerBankQuestion(questions(d)[0].id, same: true)
    check("answer same links the row", questions(d).isEmpty && d.transactions.count == 1 && d.transactions[0].bankRef == "Q"
          && d.transactions[0].note == "a note" && nothing(take(&d, near)) && d.transactions.count == 1)
    d = vault([row("12-01", -700)]); take(&d, near)
    d.answerBankQuestion(questions(d)[0].id, same: false)
    check("answer different adds the row", questions(d).isEmpty && d.transactions.count == 2 && d.transactions[1].fromBank == true
          && nothing(take(&d, near)) && d.transactions.count == 2)
    d = vault([row("12-01", -700)]); take(&d, near); d.transactions = []
    var answered = d
    answered.answerBankQuestion(questions(d)[0].id, same: true)
    check("answering after the row was deleted adds the bank row", answered.transactions.map(\.bankRef) == ["Q"] && questions(answered).isEmpty)
    check("a deleted row does not lose the bank row", take(&d, []).added == 1 && questions(d).isEmpty && d.transactions.map(\.bankRef) == ["Q"])
    d = vault([row("12-01", -700)]); take(&d, near); d.accounts = [Account(name: "B", kind: .cash)]
    d.mergeBank([], into: d.accounts[0].id, keepingTodaysBalance: true)
    check("questions of a deleted account are dropped", questions(d).isEmpty)

    // Pending.
    d = vault()
    let hold = [bank("12-10", -4_000, "CATIVO INVENTADO", pending: true)]
    check("a pending row is added as pending", take(&d, hold).added == 1 && d.transactions[0].isPending && d.transactions[0].fromBank == true
          && nothing(take(&d, hold)))
    d.transactions[0].note = "a note"; d.transactions[0].categoryID = id("Leisure", d)
    let booked = [bank("12-11", -4_000, "COMPRA CONTINENTE", ref: "B1")]
    let settled = take(&d, booked)
    check("a booked row settles the pending one", settled.settled == 1 && settled.added == 0 && settled.gone.isEmpty && d.transactions.count == 1
          && !d.transactions[0].isPending && d.transactions[0].bankRef == "B1" && d.transactions[0].note == "a note"
          && d.transactions[0].categoryID == id("Leisure", d))
    check("after settling, both versions add nothing", nothing(take(&d, booked + hold)) && d.transactions.count == 1)
    d = vault()
    take(&d, [bank("12-10", -4_000, ref: "P", pending: true)])
    check("the same reference settles too", take(&d, [bank("12-10", -4_000, ref: "P")]).settled == 1 && d.transactions.count == 1)
    d = vault([row("12-10", -900)])
    check("a pending row already booked is not added", nothing(take(&d, [bank("12-10", -900, pending: true)])) && d.transactions.count == 1
          && d.transactions[0].bankRef == nil)
    let late = [bank("12-12", -900, ref: "H", pending: true)]
    let pendingAsked = take(&d, late)
    check("a pending row near an unlinked one is asked", pendingAsked.asked == 1 && pendingAsked.added == 0)
    d.answerBankQuestion(questions(d)[0].id, same: true)
    check("a pending answer is remembered", nothing(take(&d, late)) && d.transactions.count == 1)
    check("and its booked version still matches", nothing(take(&d, [bank("12-12", -900, ref: "H")])) && d.transactions.count == 1
          && d.transactions[0].bankRef == "H")

    d = vault([row("12-09", -50, pending: true)])
    take(&d, hold)
    let gone = take(&d, [])
    check("a vanished bank pending row is offered, not removed", gone.gone.map(\.cents) == [-4_000] && d.transactions.count == 2)
    for t in d.transactions { d.removeGonePending(t.id) }
    check("only a bank pending row can be removed", d.transactions.map(\.cents) == [-50])

    // Merchant codes.
    d = vault()
    let codes: [(String, String?)] = [("7995", "Casino"), ("7800", "Casino"), ("7802", "Casino"), ("5411", "Groceries"), ("5812", "Eating out"),
        ("5814", "Eating out"), ("5541", "Car and rides"), ("5542", "Car and rides"), ("4111", "Transport"), ("4131", "Transport"),
        ("5912", "Health"), ("8011", "Health"), ("8099", "Health"), ("8211", "Education"), ("8299", "Education"),
        ("6010", "Cash withdrawals"), ("6011", "Cash withdrawals"), ("7803", nil), ("8100", nil), ("5815", nil)]
    take(&d, codes.enumerated().map { bank("12-01", -100 - $0.offset, mcc: $0.element.0) })
    check("merchant codes pick a category", codes.enumerated().allSatisfy { n, code in
        d.transactions.first { $0.cents == -100 - n }?.categoryID == code.1.flatMap { id($0, d) }
    })
    d = vault()
    take(&d, [bank("12-01", -100, "COMPRA LIDL", mcc: "7995")])
    check("a rule beats the merchant code", d.transactions[0].categoryID == id("Groceries", d))
    d = vault(); d.deleteCategory(id("Casino", d)!)
    take(&d, [bank("12-01", -100, mcc: "7995")])
    check("a missing category leaves none", d.transactions[0].categoryID == nil)
    d = vault([row("12-01", -5_000, "TRF")])
    let b = Account(name: "B", kind: .savings); d.accounts.append(b)
    d.mergeBank([bank("12-02", 5_000, "TRF")], into: b.id, keepingTodaysBalance: true)
    check("bank rows are paired as transfers", d.transactions.allSatisfy(\.isTransfer))

    // Older history.
    let history = [bank("10-01", -300), bank("11-01", -200), bank("12-01", -100), bank("12-05", -50)]
    d = vault([row("12-01", -100)])
    take(&d, history)
    check("older bank history keeps today's balance", d.transactions.count == 4 && d.balance(d.accounts[0]) == 9_850)
    d = vault([row("12-01", -100)])
    d.mergeBank(history, into: a.id, keepingTodaysBalance: false)
    check("or changes it when asked to", d.balance(d.accounts[0]) == 9_350)
    d = vault([row("12-03", -700)]); take(&d, [bank("12-01", -700)])
    d.answerBankQuestion(questions(d)[0].id, same: false)
    check("an older row answered as different keeps the balance", d.balance(d.accounts[0]) == 9_300 && d.transactions.count == 2)
    check("starting balance of a new account",
          VaultData.openingCents(rows: history + [bank("12-06", -999, pending: true)], bankCents: 5_000) == 5_650)

    // Comparing with the bank's balance.
    d = vault()
    d.accounts[0].openingCents = VaultData.openingCents(rows: history, bankCents: 5_000)
    take(&d, history)
    func compare(_ rows: [BankRow], _ cents: Int) -> StatementCheck? {
        VaultData.bankStatement(rows: rows, bankCents: cents).map { d.check($0, account: a.id) }
    }
    check("bank statement matches when the data agrees", compare(history, 5_000)?.matches == true)
    let out = compare(history, 4_960)
    check("bank statement shows the exact difference", out?.matches == false && out?.endDiff == 40 && out?.startDiff == 40)
    d.transactions.append(row("12-02", -35, "A MAIS"))
    let extra = compare(history, 5_000)
    check("bank statement shows an extra row", extra?.endDiff == -35 && extra?.startDiff == 0 && extra?.extra.map(\.cents) == [-35])
    d.transactions.removeLast()
    d.transactions.append(row("12-20", -35, "LATER"))
    let later = VaultData.bankStatement(rows: history, bankCents: 5_000).map { d.check($0, account: a.id, through: Statement.date("2026-12-24")!) }
    check("rows after the bank's last row count when checked through today", later?.extra.map(\.cents) == [-35] && later?.endDiff == -35)
    check("without through, rows after the bank's last row are ignored", compare(history, 5_000)?.endDiff == 0)
    d.transactions.removeLast()
    // Newest first, with the bank's own balances, and quotes and separators in the text.
    let listed = [bank("12-05", -50, "UM \"DOIS\"; TRES", after: 5_000), bank("12-05", -25, after: 5_050), bank("12-01", -100, after: 5_075)]
    let read = VaultData.bankStatement(rows: listed, bankCents: 5_000).map { d.check($0, account: a.id) }
    check("bank balances are used when they add up", read?.breaks.isEmpty == true && read?.statementEndCents == 5_000
          && read?.statementStartCents == 5_175 && read?.unreadable.isEmpty == true)
    let wrong = [bank("12-01", -100, after: 1), bank("12-05", -50, after: 2)]
    let computed = VaultData.bankStatement(rows: wrong, bankCents: 5_000).map { d.check($0, account: a.id) }
    check("bank balances that do not add up are worked out", computed?.breaks.isEmpty == true && computed?.statementStartCents == 5_150)
    check("no booked row, no statement", VaultData.bankStatement(rows: hold, bankCents: 0) == nil)

    ruleChecks(check)
}

/// When to warn and update, and what confirming the accounts or disconnecting does.
private func ruleChecks(_ check: (String, Bool) -> Void) {
    let now = Statement.date("2026-12-24")!
    func later(_ days: Double) -> Date { now.addingTimeInterval(days * 86_400) }
    check("consent warns from 7 days before", BankRules.consent(ends: later(8), now: now) == .fine
          && BankRules.consent(ends: later(7), now: now) == .endsSoon && BankRules.consent(ends: later(0.01), now: now) == .endsSoon
          && BankRules.consent(ends: now, now: now) == .ended && BankRules.consent(ends: nil, now: now) == .fine)
    check("an update is due after 6 hours", !BankRules.updateIsDue(last: later(-0.25), now: now)
          && BankRules.updateIsDue(last: later(-0.26), now: now) && BankRules.updateIsDue(last: nil, now: now))
    check("a gap may exist after 30 days", !BankRules.mayHaveGap(last: later(-30), now: now)
          && BankRules.mayHaveGap(last: later(-31), now: now) && !BankRules.mayHaveGap(last: nil, now: now))

    let mine = Account(name: "Mine", kind: .current, openingCents: 10_000)
    var start = VaultData.starter(); start.accounts = [mine]
    start.merge([Transaction(accountID: mine.id, date: Statement.date("2026-12-01")!, text: "FICHEIRO INVENTADO", cents: -100)])
    func item(_ key: String, _ booked: Int?, _ rows: [BankRow], failed: Bool = false) -> BankAccountData {
        BankAccountData(account: BankAccountInfo(key: key, name: "Mine", ibanTail: "123", updatesToday: 1), bookedCents: booked, rows: rows,
                        failure: failed ? BankFailure(code: .network, message: "Invented.") : nil)
    }
    let rows = [BankRow(ref: "a", date: "2026-12-02", text: "BANCO INVENTADO", cents: -300, pending: false),
                BankRow(ref: "b", date: "2026-12-03", text: "BANCO INVENTADO", cents: 500, pending: false),
                BankRow(ref: "c", date: "2026-12-04", text: "BANCO INVENTADO", cents: -50, pending: true)]
    let fetched = [item("k1", 5_000, rows), item("k2", -200, rows), item("k3", 900, [], failed: true), item("k4", 100, [])]

    var d = start
    d.applyBank(fetched, consentEnds: later(90), now: now)
    check("nothing is saved without a choice", d.bank == nil && d.transactions.count == 1 && d.accounts.count == 1)
    d.applyBank(fetched, choices: ["k1": .existing(mine.id), "k2": .existing(mine.id)], consentEnds: later(90), now: now)
    check("two bank accounts cannot go into one", d.bankChoicesClash(["k1": .existing(mine.id), "k2": .existing(mine.id)])
          && d.bank == nil && d.transactions.count == 1)

    let done = d.applyBank(fetched, choices: ["k1": .new, "k2": .existing(mine.id), "k3": .new, "k4": .skip],
                           consentEnds: later(90), now: now)
    let made = d.accounts.last!
    check("a new account ends at the bank's balance", d.accounts.count == 2 && d.bookedBalance(made) == 5_000 && d.balance(made) == 4_950
          && made.name == "Mine 123" && done.merged == [made.id, mine.id])
    check("the choices are saved as links", d.bank?.links.map(\.key) == ["k1", "k2", "k4"]
          && d.bank?.links.map(\.accountID) == [made.id, mine.id, nil] && d.bank?.links.first?.bankCents == 5_000
          && d.bank?.consentEnds == later(90) && d.bank?.lastUpdate == now)
    check("a failed account stays undecided", d.unknownBankKeys(fetched.map(\.account.key)) == ["k3"])
    check("a linked account cannot be picked again", d.bankChoicesClash(["k3": .existing(mine.id)]))

    var other = item("k1", nil, [])
    check("nothing left out, no note", other.leftOutNote == nil)
    other.foreign = 2; other.foreignBalance = true
    check("the owner is told about another currency", other.leftOutNote?.contains("2 rows are in another currency") == true
          && other.leftOutNote?.contains("balance only in another currency") == true
          && other.leftOutNote?.contains("could not be read") == false)
    var unchanged = d
    unchanged.applyBank([other], consentEnds: nil, now: later(1))
    check("a balance in another currency keeps the last euro one", unchanged.bank?.links.first?.bankCents == 5_000
          && unchanged.transactions == d.transactions)

    let count = d.transactions.count
    d.applyBank([item("k1", 5_000, rows, failed: true), item("k2", 7, [])], consentEnds: nil, now: later(1))
    check("a failed update keeps the last update's date", d.bank?.lastUpdate == now && d.bank?.consentEnds == later(90)
          && d.bank?.links.map(\.bankCents) == [5_000, 7, 100] && d.transactions.count == count)
    d.accounts.removeAll { $0.id == made.id }; d.transactions.removeAll { $0.accountID == made.id }
    let after = d.transactions.count
    d.applyBank([item("k1", 5_000, rows)], consentEnds: nil, now: later(2))
    check("a deleted account's link is not imported", d.bankTarget(d.bank!.links[0]) == nil && d.accounts.count == 1
          && d.transactions.count == after && d.bank?.lastUpdate == later(2))

    let waiting = d.transactions.first { $0.isPending }!.id
    var kept = d
    kept.keepGonePending(waiting)
    var offered = d
    check("a kept pending row is not offered again", kept.mergeBank([], into: mine.id, keepingTodaysBalance: true).gone.isEmpty
          && offered.mergeBank([], into: mine.id, keepingTodaysBalance: true).gone.map(\.id) == [waiting])
    let before = d.transactions, accounts = d.accounts
    d.disconnectBank()
    check("disconnecting keeps every transaction", d.bank == nil && d.transactions == before && d.accounts == accounts)
}
