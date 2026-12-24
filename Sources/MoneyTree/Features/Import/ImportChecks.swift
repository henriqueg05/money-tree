import Foundation
import MoneyCore

/// Reading and merging statements, with invented rows.
func importChecks(_ check: (String, Bool) -> Void) {
    check("parse PT", Money.parse("1.234,56") == 123_456)
    check("parse EN", Money.parse("-1,234.56") == -123_456)
    check("parse thousands", Money.parse("1.234") == 123_400)
    check("parse short", Money.parse("-12,5 €") == -1_250)
    check("reject text", Money.parse("abc") == nil && Money.parse("") == nil)
    check("reject bad date", Statement.date("32-13-2026") == nil)

    let csv = "Conta;0000\nTitular;X\n\nData Mov.;Data Valor;Descrição;Valor;Saldo\n01-12-2026;01-12-2026;\"CAFÉ; BAIXA\";-1,20;10,00\n01-12-2026;01-12-2026;\"CAFÉ; BAIXA\";-1,20;8,80\n02/12/2026;02/12/2026;ORDENADO;1.000,00;1.008,80\nTotal;;;;\n"
    let acc = Account(name: "A", kind: .current), other = Account(name: "B", kind: .savings)
    var d = VaultData.starter(); d.accounts = [acc, other]
    for enc in [String.Encoding.utf8, .windowsCP1252] {
        let s = Statement(csv.data(using: enc)!)
        let r = s?.transactions(account: acc.id)
        check("statement \(enc)", r?.found.count == 3 && r?.skipped == 1 && r?.found.first?.text == "CAFÉ; BAIXA" && r?.found.last?.cents == 100_000)
    }
    let split = Statement("Data,Descricao,Debito,Credito\n2026-12-01,X,\"5,00\",\n2026-12-02,Y,,\"7,00\"\n".data(using: .utf8)!)!.transactions(account: acc.id).found
    check("debit and credit columns", split.map(\.cents) == [-500, 700])
    let rows = Statement(csv.data(using: .utf8)!)!.transactions(account: acc.id).found
    check("keeps two equal coffees", d.merge(rows) == 3)
    check("second import adds nothing", d.merge(rows) == 0)
    check("balance", d.balance(acc) == 99_760)
    let day = Statement.date("05-12-2026")!
    d.merge([Transaction(accountID: acc.id, date: day, text: "TRF", cents: -5_000), Transaction(accountID: other.id, date: day, text: "TRF", cents: 5_000)])
    check("transfer is not spending", d.spent(day) == 240 && d.cashCents == 99_760)

    hidingChecks(check)
    balanceChecks(check)
    pendingChecks(check)
    checkChecks(check)
}

private func hidingChecks(_ check: (String, Bool) -> Void) {
    let cases = [
        ("TRF PT50000000001234567890154 MARIA", "TRF •••154 MARIA"),
        ("trf pt50000000001234567890154", "trf •••154"),
        ("PT50 0000 0000 1234 5678 9015 4 MARIA", "•••154 MARIA"),
        ("GB00 ABCD 1234 5678 9012 34 X", "•••234 X"),
        ("CARD 4111-1111-1111-1234", "CARD •••234"),
        ("REF 123.456.789", "REF •••789"),
        ("05-12-2026 2026.12.05 05.12.26", "05-12-2026 2026.12.05 05.12.26"),
        ("1234 05-12-2026 5678", "1234 05-12-2026 5678"),
        ("LOJA 1234 AB 123456", "LOJA 1234 AB 123456"),
        ("PT50000000001234567890154 12345", "•••154 12345"),
        ("1234567 05-12-2026 7654321", "•••567 05-12-2026 •••321"),
    ]
    check("long numbers are hidden", cases.allSatisfy { $0.0.hidingLongNumbers == $0.1 })
    check("hiding twice changes nothing", cases.allSatisfy { $0.1.hidingLongNumbers == $0.1 })
}

private func pendingChecks(_ check: (String, Bool) -> Void) {
    let a = Account(name: "A", kind: .current, openingCents: 10_000), b = Account(name: "B", kind: .savings)
    func row(_ date: String, _ text: String, _ cents: Int, pending: Bool = false, in account: Account? = nil) -> Transaction {
        Transaction(accountID: (account ?? a).id, date: Statement.date(date)!, text: text, cents: cents, pending: pending)
    }
    func wait(_ date: String, _ text: String, _ cents: Int) -> Transaction { row(date, text, cents, pending: true) }
    func vault(_ rows: [Transaction]) -> VaultData {
        var d = VaultData.starter(); d.accounts = [a, b]; d.merge(rows); return d
    }
    func json(_ d: VaultData) -> Data { let e = JSONEncoder(); e.outputFormatting = .sortedKeys; return (try? e.encode(d.transactions)) ?? Data() }
    /// Imports into A and says how many rows were added and how many settled.
    func take(_ d: inout VaultData, _ file: [Transaction]) -> (Int, Int) {
        let m = d.merge(file, into: a.id, keepingTodaysBalance: true); return (m.added, m.settled)
    }

    var d = vault([row("01-12-2026", "INVENTADA", -1_000), wait("02-12-2026", "INVENTADA CATIVA", -500)])
    check("booked and after-pending balances", d.balance(a) == 8_500 && d.bookedBalance(a) == 9_000 && d.netWorthCents == 8_500
          && d.spent(Statement.date("02-12-2026")!) == 1_500)
    check("starting balance ignores pending", d.openingCents(for: a.id, balanceNow: 9_000) == 10_000)

    // One pending row, then the bank books it a day later under a longer name.
    let oldFile = [wait("01-12-2026", "LOJA ALFA", -1_000)], newFile = [row("02-12-2026", "LOJA ALFA LISBOA", -1_000)]
    d = vault(oldFile)
    let first = d.transactions[0].id
    let settled = take(&d, newFile)
    check("a booked row settles the pending one in place", settled == (0, 1) && d.transactions.count == 1 && d.transactions[0].id == first
          && !d.transactions[0].isPending && d.transactions[0].text == "LOJA ALFA LISBOA" && d.transactions[0].date == newFile[0].date)
    let after = json(d), twice = take(&d, newFile), old = take(&d, oldFile)
    check("after settling, neither statement adds anything", twice == (0, 0) && old == (0, 0) && json(d) == after)
    d = vault(oldFile)
    let same = take(&d, [row("01-12-2026", "LOJA ALFA", -1_000)])
    let again = take(&d, oldFile)
    check("an identical booked row settles", same == (0, 1) && again == (0, 0) && d.transactions.count == 1 && !d.transactions[0].isPending)

    let two = [wait("01-12-2026", "LOJA ALFA", -1_000), wait("01-12-2026", "LOJA ALFA", -1_000)]
    let one = [row("01-12-2026", "LOJA ALFA", -1_000)]
    d = vault(two)
    let half = take(&d, one), halfAgain = take(&d, one), halfOld = take(&d, two)
    check("two pending and one booked settle once", half == (0, 1) && halfAgain == (0, 0) && halfOld == (0, 0)
          && d.transactions.map(\.isPending) == [false, true])
    d = vault(oldFile)
    let both = take(&d, one + one), bothAgain = take(&d, one + one)
    check("one pending and two booked leave two rows", both == (1, 1) && bothAgain == (0, 0)
          && d.transactions.count == 2 && !d.transactions.contains(where: \.isPending))

    d = vault(one)
    let extra = take(&d, one + oldFile), extraAgain = take(&d, one + oldFile)
    check("a pending twin of a booked row is kept", extra == (1, 0) && extraAgain == (0, 0) && d.transactions.map(\.isPending) == [false, true])
    d = vault(one)
    let seen = take(&d, oldFile)
    check("a pending row already booked is not added", seen == (0, 0) && d.transactions.count == 1)

    /// Which of the pending rows are still pending after the booked ones arrive.
    func left(_ pending: [Transaction], _ booked: [Transaction]) -> [String] {
        var d = vault(pending); d.merge(booked)
        return d.transactions.filter(\.isPending).map(\.text)
    }
    let alfaBeta = [wait("01-12-2026", "LOJA ALFA", -1_000), wait("02-12-2026", "LOJA BETA", -1_000)]
    check("same amount and merchant is matched first", left(alfaBeta, [row("03-12-2026", "LOJA BETA", -1_000)]) == ["LOJA ALFA"]
          && left(alfaBeta, [row("03-12-2026", "OUTRA GAMA", -1_000), row("04-12-2026", "LOJA ALFA", -1_000)]) == [])
    check("then the same amount, before a near one",
          left([wait("01-12-2026", "LOJA ALFA", -1_100), wait("02-12-2026", "OUTRA GAMA", -1_000)], [row("03-12-2026", "LOJA ALFA", -1_000)]) == ["LOJA ALFA"])
    d = vault([wait("02-12-2026", "LOJA ALFA", -1_000), wait("01-12-2026", "LOJA ALFA", -1_000)])
    d.merge([row("03-12-2026", "LOJA ALFA", -1_000)])
    check("the older pending row wins", d.transactions.filter(\.isPending).map(\.date) == [Statement.date("02-12-2026")!])

    func settles(_ text: String, _ cents: Int, on date: String = "02-12-2026", in account: Account? = nil) -> Bool {
        left([wait("01-12-2026", "LOJA ALFA", -1_000)], [row(date, text, cents, in: account)]).isEmpty
    }
    check("20 percent either way, same merchant only", settles("LOJA ALFA", -1_200) && settles("LOJA ALFA", -800)
          && !settles("LOJA ALFA", -1_201) && !settles("LOJA ALFA", -799) && !settles("OUTRA GAMA", -1_200))
    check("within 10 days and never before", settles("LOJA ALFA", -1_000, on: "11-12-2026") && settles("LOJA ALFA", -1_000, on: "01-12-2026")
          && !settles("LOJA ALFA", -1_000, on: "12-12-2026") && !settles("LOJA ALFA", -1_000, on: "30-11-2026"))
    check("never the other sign or account", !settles("LOJA ALFA", 1_000) && !settles("LOJA ALFA", -1_000, in: b))

    d = vault([wait("01-12-2026", "CATIVO INVENTADO", -2_000), wait("01-12-2026", "CATIVO OUTRO", -3_000)])
    d.transactions[1].categoryID = categoryID("Leisure", d); d.transactions[1].note = "a note"
    d.merge([row("02-12-2026", "COMPRA CONTINENTE", -2_000), row("02-12-2026", "COMPRA LIDL", -3_000)])
    check("settling keeps category and note", d.transactions.map(\.categoryID) == [categoryID("Groceries", d), categoryID("Leisure", d)]
          && d.transactions.map(\.note) == ["", "a note"])

    for header in ["Estado", "Situação", "Situacao", "Status"] {
        let csv = "Data;Descricao;Valor;\(header)\n01-12-2026;A;-1,00;Pendente\n01-12-2026;B;-1,00;cativo\n01-12-2026;C;-1,00;Contabilizado\n01-12-2026;D;-1,00;\n"
        let found = Statement(Data(csv.utf8))!.transactions(account: a.id).found
        check("state column \(header)", found.map(\.isPending) == [true, true, false, false])
    }

    let waiting = wait("01-12-2026", "X", -1)
    check("stale after 14 days", !waiting.isStale(now: Statement.date("15-12-2026")!) && waiting.isStale(now: Statement.date("16-12-2026")!)
          && !row("01-12-2026", "X", -1).isStale(now: Statement.date("16-12-2026")!))

    let now = Statement.date("05-12-2026")!
    var charges = ["01-10-2026", "01-11-2026", "01-12-2026"].map { row($0, "NETFLIX", -800) }
    let steady = vault(charges + [wait("03-12-2026", "NETFLIX", -900)]).subscriptions(now: now)
    charges[2].pending = true
    check("subscriptions ignore pending", steady.map(\.cents) == [800] && steady.first?.priceRise == false && vault(charges).subscriptions(now: now).isEmpty)

    let out = wait("01-12-2026", "TRF", -5_000), into = row("01-12-2026", "TRF", 5_000, in: b)
    d = vault([out]); d.merge([into])
    var reverse = vault([into]); reverse.merge([out])
    let unpaired = !(d.transactions + reverse.transactions).contains(where: \.isTransfer)
    d.merge([row("02-12-2026", "TRF", -5_000)])
    check("transfers are paired once booked", unpaired && d.transactions.count == 2 && d.transactions.allSatisfy(\.isTransfer))

    d = vault([row("01-12-2026", "INVENTADA", -100), wait("05-12-2026", "LOJA ALFA", -1_000)])
    d.accounts[0].openingCents = d.openingCents(for: a.id, balanceNow: 7_000)
    let file = [row("06-12-2026", "LOJA ALFA", -1_000), row("01-10-2026", "ANTIGA", -300), wait("01-09-2026", "ANTIGA CATIVA", -40)]
    let older = d.olderRows(in: file, account: a.id), mixed = take(&d, file)
    check("older history beside a settlement", older.count == 1 && older.cents == -300 && mixed == (2, 1)
          && d.bookedBalance(d.accounts[0]) == 6_000 && d.balance(d.accounts[0]) == 5_960)
}
