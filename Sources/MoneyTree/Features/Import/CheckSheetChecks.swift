import Foundation
import MoneyCore

// Self-tests for checking the app against a statement, all with invented rows.

private let account = Account(name: "A", kind: .current, openingCents: 10_000)
private let savings = Account(name: "B", kind: .savings)

/// Oldest first: two rows on each of the first two days. The balance starts at 100,00.
private let base = [
    "01-12-2026;ALFA;-1,00;99,00",
    "01-12-2026;BETA;-2,00;97,00",
    "02-12-2026;GAMA;-3,00;94,00",
    "02-12-2026;DELTA;10,00;104,00",
    "03-12-2026;EPSILON;-0,50;103,50",
]

private func statement(_ lines: [String], header: String = "Data;Descricao;Valor;Saldo") -> Statement {
    Statement(Data(([header] + lines).joined(separator: "\n").utf8))!
}

private func vault(_ lines: [String]) -> VaultData {
    var d = VaultData(); d.accounts = [account, savings]
    d.merge(statement(lines).transactions(account: account.id).found)
    return d
}

private func row(_ date: String, _ text: String, _ cents: Int, pending: Bool = false, in a: Account = account) -> Transaction {
    Transaction(accountID: a.id, date: Statement.date(date)!, text: text, cents: cents, pending: pending)
}

private func json<T: Encodable>(_ value: T) -> Data {
    let e = JSONEncoder(); e.outputFormatting = .sortedKeys
    return (try? e.encode(value)) ?? Data()
}

func checkChecks(_ check: (String, Bool) -> Void) {
    readingChecks(check)
    findingChecks(check)
    defectChecks(check)
}

private func readingChecks(_ check: (String, Bool) -> Void) {
    let amounts = [(",40", 40), ("0,4", 40), ("-,40", -40), ("1 234,56", 123_456), ("1\u{A0}234,56", 123_456),
                   ("-1\u{202F}234,56", -123_456), ("1\u{202F}234,56\u{A0}€", 123_456)]
    check("short and spaced amounts", amounts.allSatisfy { Money.parse($0.0) == $0.1 })
    check("a day the month does not have is refused", Statement.date("31-02-2026") == nil && Statement.date("29-02-2028") != nil)

    let stray = statement(["01-12-2026;LOJA 5\" X;-1,00;99,00", "02-12-2026;B;-2,00;97,00"]).read(account: account.id)
    check("a quote inside a field is text", stray.rows.map(\.transaction.text) == ["LOJA 5\" X", "B"] && stray.problems.isEmpty)
    let open = statement(["01-12-2026;\"ABERTO;-1,00;99,00", "02-12-2026;B;-2,00;97,00"]).read(account: account.id)
    check("an unclosed quote swallows nothing", open.rows.map(\.line) == [2, 3] && open.problems.isEmpty)

    let long = statement(["01-12-2026;\"LINHA\nDUPLA\";-1,00;99,00", "", "sem data;C;-1,00;98,00", "Fim do extrato",
                          "02-12-2026;D;x;98,00", "03-12-2026;E;-1,00;abc"])
    let read = long.read(account: account.id)
    check("unread rows are listed with their lines", read.rows.map(\.line) == [2, 8]
          && read.problems.map(\.line) == [5, 6, 7, 8]
          && read.problems.map(\.reason) == [.noDate, .notATableRow, .noAmount, .unreadableBalance]
          && read.problems.map(\.hasAmount) == [true, false, false, true])
    let counted = long.transactions(account: account.id)
    check("a row with only its balance unreadable is kept", counted.found.count == 2 && counted.skipped == 3 && read.rows.last?.balance == nil)

    let hidden = statement(["x;PT50000000001234567890154;-1,00;1,00"]).read(account: account.id)
    check("listed rows hide long numbers", hidden.problems.first?.text == "x; •••154; -1,00; 1,00")

    let split = statement(["01-12-2026;A;5,0x;7,00", "01-12-2026;B;-;7,00"], header: "Data;Descricao;Debito;Credito").read(account: account.id)
    check("an unreadable debit is not taken as empty", split.rows.map(\.transaction.cents) == [700] && split.problems.map(\.line) == [2])

    let two = statement(["01-12-2026;A;-1,00;5,00;9,00"], header: "Data;Descricao;Valor;Saldo Disponível;Saldo Contabilístico")
    check("the booked balance column is preferred", two.balanceCol == 4)
}

private func findingChecks(_ check: (String, Bool) -> Void) {
    let file = statement(base), newestFirst = statement(base.reversed())
    let full = vault(base)
    let forward = full.check(file, account: account.id), backward = full.check(newestFirst, account: account.id)
    check("a matching statement, oldest first", forward.matches && !forward.newestFirst && forward.breaks.isEmpty
          && forward.statementStartCents == 10_000 && forward.statementEndCents == 10_350)
    check("a matching statement, newest first", backward.matches && backward.newestFirst && backward.breaks.isEmpty
          && backward.statementStartCents == 10_000 && backward.statementEndCents == 10_350)

    // One missing row.
    var d = full
    d.transactions.removeAll { $0.text == "GAMA" }
    let before = json(d.transactions)
    let missing = d.check(file, account: account.id), missingBackward = d.check(newestFirst, account: account.id)
    check("checking changes nothing", json(d.transactions) == before)
    check("a missing row, to the line and cent", missing.missing.map(\.row.line) == [4] && missing.missing.map(\.row.transaction.cents) == [-300]
          && missing.endDiff == 300 && missing.startDiff == 0 && missing.extra.isEmpty && missing.startCorrection == nil
          && missingBackward.missing.map(\.row.line) == [4] && missingBackward.endDiff == 300)
    if let m = missing.missing.first { d.addMissing(m.row); d.addMissing(m.row) }
    check("adding it once settles the finding", d.transactions.count == 5 && d.check(file, account: account.id).matches)

    // One duplicated row. The copy with the owner's note is the one that stays.
    d = full
    var copy = row("02-12-2026", "DELTA", 1_000)
    copy.note = "a note"
    d.transactions.append(copy)
    let doubled = d.check(file, account: account.id)
    check("a duplicated row, to the cent", doubled.extra.map(\.cents) == [1_000] && doubled.extra.first?.id != copy.id
          && doubled.endDiff == 1_000 && doubled.startDiff == 0 && doubled.missing.isEmpty)
    doubled.extra.forEach { d.deleteExtra($0.id) }
    check("deleting it settles the finding", d.transactions.count == 5 && d.check(file, account: account.id).matches
          && d.transactions.contains { $0.id == copy.id })

    // One row that cannot be read.
    var lines = base
    lines[2] = "??;GAMA;-3,00;94,00"
    let unread = full.check(statement(lines), account: account.id)
    check("an unreadable row, to the line and cent", unread.unreadable.map(\.line) == [4] && unread.unreadable.map(\.reason) == [.noDate]
          && unread.breaks == [ChainBreak(line: 5, expected: 10_700, found: 10_400)] && unread.breaks.first?.difference == -300
          && unread.extra.map(\.cents) == [-300] && unread.endDiff == 0 && unread.startDiff == 0 && !unread.matches)

    // A wrong starting balance.
    d = full
    d.accounts[0].openingCents = 10_040
    let off = d.check(file, account: account.id)
    check("a wrong starting balance, to the cent", off.startDiff == 40 && off.endDiff == 40 && off.missing.isEmpty && off.extra.isEmpty
          && off.startCorrection == StartCorrection(account: account.id, oldCents: 10_040, newCents: 10_000))
    if let c = off.startCorrection { d.correctStart(c); d.correctStart(c) }
    check("correcting it settles the finding", d.accounts[0].openingCents == 10_000 && d.check(file, account: account.id).matches)

    // An unreadable movement before the first row must not be taken for a wrong start.
    d = full
    d.accounts[0].openingCents = 10_040
    let early = d.check(statement(["??;ZETA;-0,40;100,00"] + base), account: account.id)
    let earlyBackward = d.check(statement(base.reversed() + ["??;ZETA;-0,40;100,00"]), account: account.id)
    check("no starting balance offered past an unreadable row", early.startDiff == 40 && early.startCorrection == nil
          && earlyBackward.startDiff == 40 && earlyBackward.startCorrection == nil)

    lines = base
    lines[4] = "03-12-2026;EPSILON;-0,50;103,10"
    for (order, line) in [(lines, 6), (Array(lines.reversed()), 2)] {
        let broken = full.check(statement(order), account: account.id)
        check("a break in the file's balance, line \(line)", broken.breaks == [ChainBreak(line: line, expected: 10_350, found: 10_310)]
              && broken.endDiff == 40 && broken.startDiff == 0 && broken.missing.isEmpty && broken.extra.isEmpty)
    }

    d = full
    d.transactions.removeAll { $0.text == "GAMA" }
    let bare = statement(base.map { String($0[..<$0.lastIndex(of: ";")!]) }, header: "Data;Descricao;Valor")
    let plain = d.check(bare, account: account.id)
    check("without a balance column only rows are compared", !plain.hasBalance && plain.endDiff == nil && plain.startDiff == nil
          && plain.startCorrection == nil && plain.missing.map(\.row.line) == [4] && plain.extra.isEmpty)

    // A row typed by hand, under other words, is not reported twice.
    d = full
    d.transactions[2].text = "TYPED BY HAND"
    check("same day and amount counts as the same row", d.check(file, account: account.id).matches)
}

private func defectChecks(_ check: (String, Bool) -> Void) {
    // Two identical coffees, one in each of two exports.
    let coffee = "05-12-2026;CAFE;-1,20;"
    var d = vault([coffee + "98,80"])
    let second = statement([coffee + "97,60"])
    let added = d.merge(second.transactions(account: account.id).found)
    let split = d.check(second, account: account.id)
    check("a second identical payment is pointed out", added == 0 && split.startDiff == 120 && split.endDiff == 120
          && split.possibleSecond.map(\.line) == [2] && split.startCorrection?.newCents == 9_880)
    var corrected = d
    if let r = split.possibleSecond.first { d.addMissing(r) }
    let then = d.check(second, account: account.id)
    check("adding it settles the finding", d.transactions.count == 2 && then.matches && then.earlierSameDay.count == 1
          && then.possibleSecond.isEmpty)
    if let c = split.startCorrection { corrected.correctStart(c) }
    check("or the start can be corrected", corrected.check(second, account: account.id).matches)

    d = vault([coffee + "98,80"])
    let both = statement([coffee + "98,80", coffee + "97,60"])
    let one = d.check(both, account: account.id)
    if let m = one.missing.first { d.addMissing(m.row) }
    check("a missing twin is added beside its equal", one.missing.map(\.row.line) == [3] && one.endDiff == 120
          && d.transactions.count == 2 && d.check(both, account: account.id).matches)

    // Pending rows leave the earliest booked day where history begins.
    d = VaultData(); d.accounts = [account]
    d.merge([row("05-11-2026", "CATIVO", -500, pending: true), row("20-11-2026", "DOIS", -100)])
    let booked = d.bookedBalance(account)
    d.merge([row("10-11-2026", "ANTIGA", -300)], into: account.id, keepingTodaysBalance: true)
    check("an earlier pending row does not hide older history", d.bookedBalance(d.accounts[0]) == booked)

    // A pending row booked for a slightly different amount.
    let file = statement(["01-12-2026;X;-1,00;99,00", "03-12-2026;LOJA ALFA;-10,50;88,50"])
    d = vault(["01-12-2026;X;-1,00;99,00"])
    d.merge([row("02-12-2026", "LOJA ALFA", -1_000, pending: true)])
    var imported = d
    let waiting = d.check(file, account: account.id)
    check("a row still pending is marked", waiting.missing.map(\.pendingInApp) == [true] && waiting.endDiff == 1_050
          && waiting.startDiff == 0 && waiting.extra.isEmpty)
    if let m = waiting.missing.first { d.addMissing(m.row) }
    check("adding it settles the pending row", d.transactions.count == 2 && !d.transactions.contains(where: \.isPending)
          && d.balance(account) == 8_850 && d.check(file, account: account.id).matches)
    imported.merge(file.transactions(account: account.id).found)
    let again = imported.merge(file.transactions(account: account.id).found)
    check("so does importing, once", again == 0 && imported.balance(account) == 8_850 && imported.check(file, account: account.id).matches)

    // A deleted duplicate hands its transfer mark to the row left behind.
    d = VaultData(); d.accounts = [account, savings]
    d.transactions = [row("01-12-2026", "TRF", -5_000), row("01-12-2026", "TRF", -5_000), row("01-12-2026", "TRF", 5_000, in: savings)]
    d.transactions[0].isTransfer = true
    d.transactions[2].isTransfer = true
    d.deleteExtra(d.transactions[0].id)
    check("deleting a paired duplicate keeps the transfer", d.transactions.map(\.isTransfer) == [true, true])
}
