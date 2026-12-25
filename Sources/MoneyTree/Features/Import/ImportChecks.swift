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
    replacedChecks(check)
    encodingChecks(check)
    samePaymentChecks(check)
    fileKindChecks(check)
}

/// Files named .xls or .xlsx: an HTML table is read, real Excel is told apart.
private func fileKindChecks(_ check: (String, Bool) -> Void) {
    let a = Account(name: "A", kind: .current)
    let csv = """
    Data;Descrição;Valor;Saldo
    01-12-2026;CAFÉ & PÃO <NOVO>;-1,20;1.098,80
    02-12-2026;LOJA ALFA LISBOA;-10,00;1.088,80
    03-12-2026;ORDENADO INVENTADO;1.000,00;2.088,80

    """
    let page = """
    <!DOCTYPE html>
    <html><head><meta charset="utf-8"><style>td { x: "<table>" }</style></head><body>
    <!-- <table><tr><td>Data</td> -->
    <table><tr><td>Conta inventada</td></tr><tr><td>
    <TABLE border="1" summary='a > b'>
    <thead><tr><th>Data</th><th>Descri&ccedil;&atilde;o</th><th>Valor</th><th>Saldo</th></tr></thead>
    <tbody>
    <tr><td>01-12-2026</td><td><b>CAF&#201;</b> &amp;
       P&#xC3;O &lt;NOVO&gt;</td><td align=right>-1,20&nbsp;&euro;</td><td>1&nbsp;098,80</td></tr>
    <tr><td>02-12-2026<td>LOJA<br>ALFA <span>LIS</span>BOA<td>-10,00<td>1.088,80
    <tr><td>03-12-2026</td><td>ORDENADO INVENTADO</td><td>1.000,00</td><td>2.088,80</td></tr>
    <tr><td colspan="4">&nbsp;</td></tr>
    </tbody></table>
    </td></tr></table></body></html>
    """
    func rows(_ text: String) -> [Transaction] { Statement(Data(text.utf8))?.transactions(account: a.id).found ?? [] }
    func same(_ x: [Transaction], _ y: [Transaction]) -> Bool {
        x.map(\.date) == y.map(\.date) && x.map(\.text) == y.map(\.text) && x.map(\.cents) == y.map(\.cents)
    }
    let plain = Statement(Data(csv.utf8)), table = Statement(Data(page.utf8))
    check("an HTML table reads as the CSV does", rows(csv).count == 3 && same(rows(page), rows(csv))
          && table?.header == plain?.header && table?.read(account: a.id).rows.map(\.balance) == [109_880, 108_880, 208_880]
          && table?.read(account: a.id).problems.isEmpty == true)
    check("an HTML table keeps the file's line numbers", table?.read(account: a.id).rows.map(\.line) == [8, 10, 11])
    check("an HTML table in Windows-1252 reads the same",
          page.data(using: .windowsCP1252).flatMap { Statement($0) }.map { same($0.transactions(account: a.id).found, rows(csv)) } == true)
    let spanned = "<table><tr><th>Data</th><th colspan=2>Descricao</th><th>Valor</th></tr>"
        + "<tr><td>01-12-2026</td><td colspan='2'>X</td><td>-1,00</td></tr></table>"
    check("a cell over two columns leaves the second empty",
          Statement(Data(spanned.utf8))?.rows == [["01-12-2026", "X", "", "-1,00"]])
    let broken = ["<table", "<table><tr><td", "<table><tr><td a=\"", "<!-- <table>", "<table><tr><td>&#99999999;&;</td></table></tr></td>",
                  "</table><table></tr></td>", String(repeating: "<table><tr><td>", count: 2_000)]
    check("broken pages give nothing", broken.allSatisfy { Statement(Data($0.utf8)) == nil })
    let cut = String(page.prefix(upTo: page.range(of: "</tbody>")!.lowerBound))
    check("a page cut short keeps its rows", same(rows(cut), rows(csv)))

    let excel = [Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1]), Data([0x50, 0x4B, 0x03, 0x04]) + Data(csv.utf8)]
    check("real Excel is told apart", excel.allSatisfy { Statement.isExcel($0) && Statement($0) == nil }
          && !Statement.isExcel(Data(csv.utf8)) && !Statement.isExcel(Data(page.utf8)))

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    func picked(_ name: String, _ data: Data) -> Result<Statement, StatementFailure> {
        let url = folder.appendingPathComponent(name)
        try? data.write(to: url)
        return readStatement(.success(url))
    }
    func message(_ r: Result<Statement, StatementFailure>) -> String? {
        if case .failure(let f) = r { f.message } else { nil }
    }
    check("each file gets its own message", message(picked("a.xlsx", excel[1])) == StatementFailure.excel.message
          && message(picked("b.xls", Data("nothing".utf8))) == StatementFailure.noTable.message
          && message(picked("c.xls", Data(page.utf8))) == nil && message(picked("d.xls", Data(csv.utf8))) == nil)
}

/// Two exports word one payment differently.
private func samePaymentChecks(_ check: (String, Bool) -> Void) {
    let a = Account(name: "A", kind: .current, openingCents: 10_000), b = Account(name: "B", kind: .savings)
    func row(_ text: String, _ cents: Int = -1_230, _ date: String = "07-12-2026", pending: Bool = false,
             in account: Account? = nil) -> Transaction {
        Transaction(accountID: (account ?? a).id, date: Statement.date(date)!, text: text, cents: cents, pending: pending)
    }
    func vault(_ rows: [Transaction]) -> VaultData {
        var d = VaultData.starter(); d.accounts = [a, b]; d.merge(rows); return d
    }
    func asked(_ d: VaultData, _ file: [Transaction]) -> [SamePayment] { d.samePayments(in: file, account: a.id) }
    @discardableResult
    func take(_ d: inout VaultData, _ file: [Transaction], _ answer: SameAnswer? = nil) -> Merged {
        let same = answer.map { x in Dictionary(uniqueKeysWithValues: asked(d, file).map { ($0.id, x) }) } ?? [:]
        return d.merge(file, into: a.id, keepingTodaysBalance: true, same: same)
    }
    /// Neither file adds or asks anything, and nothing changes.
    func settled(_ d: VaultData, _ files: [[Transaction]]) -> Bool {
        files.allSatisfy { file in
            var x = d, y = d
            let m = take(&x, file)
            return m.added == 0 && m.held == 0 && asked(d, file).isEmpty && y.merge(file) == 0 && x.transactions == d.transactions
        }
    }

    let short = [row("SUPERMERCADO INVENT")], full = [row("SUPERMERCADO INVENTADO LISBOA")]
    var start = vault(short)
    start.transactions[0].note = "a note"; start.transactions[0].categoryID = categoryID("Leisure", start)
    let id = start.transactions[0].id, balance = start.balance(a)
    let found = asked(start, full)
    check("a description cut at another length is asked about", found.count == 1 && found[0].id == id
          && found[0].row.text == full[0].text)

    var d = start
    let held = take(&d, full)
    check("unanswered, it is not added", held.held == 1 && held.added == 0 && d.transactions == start.transactions && d.sections.isEmpty)

    let answered = take(&d, full, .same)
    check("same keeps the fuller text, the label, the note and the balance", answered.added == 0 && answered.held == 0
          && d.transactions.count == 1 && d.transactions[0].id == id && d.transactions[0].text == full[0].text
          && d.transactions[0].note == "a note" && d.transactions[0].categoryID == categoryID("Leisure", d) && d.balance(a) == balance)
    check("after same, neither file adds anything", settled(d, [short, full]))
    let saved = try? JSONDecoder().decode(VaultData.self, from: JSONEncoder().encode(d))
    check("the other wording is remembered in the file", saved.map { settled($0, [short, full]) } == true)

    var other = vault(full)
    take(&other, short, .same)
    check("same keeps the text here when it is the fuller", other.transactions.map(\.text) == [full[0].text]
          && settled(other, [short, full]))

    let broken = [row("CAF\u{FFFD} INVENTADO DA PRACA")], clean = [row("CAFÉ INVENTADO")]
    var first = vault(broken), second = vault(clean)
    take(&first, clean, .same); take(&second, broken, .same)
    check("text without broken characters beats a fuller broken one", first.transactions.map(\.text) == [clean[0].text]
          && second.transactions.map(\.text) == [clean[0].text] && settled(first, [clean, broken]) && settled(second, [clean, broken]))

    d = start
    let both = take(&d, full, .two)
    check("two payments keeps both, and neither file adds again", both.added == 1 && d.transactions.count == 2
          && settled(d, [short, full]))

    // Two rows of one file stay two, also when they are two wordings of a row here.
    d = start
    take(&d, full, .same)
    let pair = take(&d, short + full)
    check("two rows of one file are two payments", pair.added == 1 && d.transactions.count == 2)
    let fresh = vault([])
    check("two rows of one new file are not asked about", asked(fresh, short + full).isEmpty)
    check("a row the file has as well is not paired", asked(start, short + full).isEmpty)

    d = vault([row("LOJA ALFA")])
    let two = [row("LOJA ALFA LISBOA"), row("LOJA ALFA PORTO")]
    let one = take(&d, two, .same)
    check("pairing is one to one", one.added == 1 && d.transactions.count == 2)
    d = vault([row("LOJA ALFA"), row("LOJA BETA")])
    check("the nearer text is paired", asked(d, [row("LOJA BETA LISBOA")]).map(\.here.text) == ["LOJA BETA"])

    check("another day, amount or account is not asked about",
          asked(start, [row("OUTRA", -1_230, "08-12-2026"), row("OUTRA", -1_231), row("OUTRA", 1_230)]).isEmpty
          && asked(vault([row("LOJA", in: b)]), full).isEmpty)
    check("a pending row of the file is not asked about", asked(start, [row("OUTRA", pending: true)]).isEmpty)

    d = vault([row("LOJA ALFA", pending: true)])
    let booked = take(&d, [row("LOJA ALFA LISBOA")])
    check("a row that settles a pending one is not asked about", booked.settled == 1 && booked.held == 0)

    var linked = vault([row("LOJA DO BANCO")])
    linked.transactions[0].isTransfer = true; linked.transactions[0].fromBank = true
    check("transfers and rows from the bank are asked about", asked(linked, full).count == 1)

    // A row read badly before counts as what it meant, for the questions as for the merge.
    d = vault([row("CAFÃ‰"), row("OUTRA", -500)])
    check("a reread row is accounted for", asked(d, [row("CAFÉ"), row("LOJA")]).isEmpty)

    let machine = vault([row("MAQUINA ALFA", -100), row("DEVOLUCAO MAQUINA ALFA", 60)])
    let netted = [row("MAQUINA ALFA", -40)]
    check("a replaced pair is asked about only as that", asked(machine, netted).isEmpty
          && machine.replacements(in: netted, account: a.id).count == 1)
    let listed = netted + [row("MAQUINA ALF", -100)]
    check("a row asked about as the same is not offered for replacing", asked(machine, listed).count == 1
          && machine.replacements(in: listed, account: a.id).isEmpty)

    // Joined first, replaced later: every wording stays known.
    d = vault([row("MAQUINA ALF", -100), row("DEVOLUCAO MAQUINA ALFA", 60)])
    take(&d, [row("MAQUINA ALFA", -100)], .same)
    let replaced = d.replacements(in: netted, account: a.id)
    d.merge(netted, into: a.id, keepingTodaysBalance: true,
            answers: Dictionary(uniqueKeysWithValues: replaced.map { ($0.id, .swap) }))
    check("wordings survive a replacement", d.transactions.count == 1
          && settled(d, [[row("MAQUINA ALF", -100)], [row("MAQUINA ALFA", -100)], netted]))
}

/// One statement saved in different ways must give the same rows.
private func encodingChecks(_ check: (String, Bool) -> Void) {
    let a = Account(name: "A", kind: .current)
    let plain = """
    Data;Descrição;Valor;Saldo
    01-12-2026;CAFÉ CENTRAL;-1,20;98,80
    02-12-2026;PRESTAÇÃO SÃO JOÃO;-10,00;88,80
    03-12-2026;Pão d’Ouro Nº 2 – 1ª €;-3,00;85,80

    """
    func rows(_ data: Data) -> [Transaction] { Statement(data)?.transactions(account: a.id).found ?? [] }
    func texts(_ data: Data) -> [String] { rows(data).map(\.text) }
    let right = texts(Data(plain.utf8))
    check("real accents and signs are left alone", right == ["CAFÉ CENTRAL", "PRESTAÇÃO SÃO JOÃO", "Pão d’Ouro Nº 2 – 1ª €"])
    var saved = VaultData.starter(); saved.accounts = [a]; saved.merge(rows(Data(plain.utf8)))

    func same(_ name: String, _ data: Data?) {
        var d = saved
        check("\(name) reads as UTF-8 does, and adds nothing", data.map { texts($0) == right && d.merge(rows($0)) == 0 } == true)
    }
    same("UTF-8 with a mark", Data([0xEF, 0xBB, 0xBF]) + Data(plain.utf8))
    same("Windows-1252", plain.data(using: .windowsCP1252))
    same("Mac Roman", plain.data(using: .macOSRoman))
    same("UTF-16 LE with a mark", plain.data(using: .utf16LittleEndian).map { Data([0xFF, 0xFE]) + $0 })
    same("UTF-16 BE with a mark", plain.data(using: .utf16BigEndian).map { Data([0xFE, 0xFF]) + $0 })
    same("UTF-16 LE without a mark", plain.data(using: .utf16LittleEndian))
    same("UTF-16 BE without a mark", plain.data(using: .utf16BigEndian))
    let twice = String(data: Data(plain.utf8), encoding: .windowsCP1252).map { Data($0.utf8) }
    same("text decoded twice", twice)
    same("another separator, tab", Data(plain.replacingOccurrences(of: ";", with: "\t").utf8))
    let quoted = plain.split(separator: "\n").map { $0.split(separator: ";").map { "\"\($0)\"" }.joined(separator: ",") }
    same("another separator, comma", Data(quoted.joined(separator: "\n").utf8))

    func one(_ text: String, _ encoding: String.Encoding) -> [String] {
        texts("Data;Descricao;Valor\n01-12-2026;\(text);-1,00\n".data(using: encoding)!)
    }
    check("one Mac Roman letter is enough", ["CAFÉ", "MAÇÃ", "Café", "Simão"].allSatisfy { one($0, .macOSRoman) == [$0] })
    check("short Windows-1252 files stay as they are",
          ["CAFÉ", "MAÇÃ", "Café", "d’ouro", "porto–gaia", "Škoda", "12 €", "N.º 1ª", "«MAÇÃ»"].allSatisfy { one($0, .windowsCP1252) == [$0] })
    check("text that only looks decoded twice stays", ["«MAÇÃ»", "JOSÉ»", "SÃO…", "Â"].allSatisfy { one($0, .utf8) == [$0] })

    // Rows saved by an earlier version from a badly read file.
    func old(_ text: String) -> VaultData {
        var d = VaultData.starter(); d.accounts = [a]
        d.transactions = [Transaction(accountID: a.id, date: Statement.date("01-12-2026")!, text: text, cents: -100)]
        return d
    }
    func added(_ stored: String, _ now: String) -> Int {
        var d = old(stored)
        return d.merge(rows(Data("Data;Descricao;Valor\n01-12-2026;\(now);-1,00\n".utf8)))
    }
    let misread = String(data: "CAFÉ".data(using: .macOSRoman)!, encoding: .windowsCP1252)!
    check("an old row decoded twice is not added again", added("CAFÃ‰", "CAFÉ") == 0 && added("CAFÃ‰", "CAFÃ‰") == 0)
    check("an old row read in the wrong encoding is not added again", added(misread, "CAFÉ") == 0)
    check("another description is still added", added("CAFÃ‰", "CASA") == 1)

    check("broken characters are noticed", ["CAF\u{FFFD}", "CAFÃ‰ X", "PRESTAÃ‡ÃƒO", "12 â‚¬", "Nº Âº"].allSatisfy(\.looksBroken))
    check("real text is not called broken", (right + ["SÃO", "AÇÃO", "«MAÇÃ»", "MAÇÃ", "Âncora"]).allSatisfy { !$0.looksBroken })

    // Stray quotes: nothing is joined, whichever rows the file holds.
    let head = "Data;Descricao;Valor"
    let stray = ["01-12-2026;LOJA \"ALFA;-5,00", "02-12-2026;PADARIA;-3,00", "03-12-2026;TV 32\";-9,00", "04-12-2026;\"LOJA BETA;-4,00", "05-12-2026;GAMA;-1,00"]
    let joined = rows(Data(([head] + stray).joined(separator: "\n").utf8))
    check("stray quotes join no lines", joined.map(\.cents) == [-500, -300, -900, -400, -100])

    let balances = ["Saldo anterior", "SALDO INICIAL", "Saldo contabilístico", "Saldo disponível:", "Saldo final em 30-11-2026"]
    let file = "Data;Descricao;Valor;Saldo\n01-12-2026;LOJA;-1,00;99,00\n"
        + balances.map { "01-12-2026;\($0);99,00;99,00\n" }.joined()
    let read = Statement(Data(file.utf8))!.read(account: a.id)
    check("balance lines are listed and not read as payments", read.rows.map(\.transaction.cents) == [-100]
          && read.problems.map(\.reason) == balances.map { _ in .balanceLine } && !read.problems.contains(where: \.hasAmount))
    let unsummed = Statement(Data("Data;Descricao;Valor\n01-12-2026;Saldo inicial;99,00\n".utf8))!
    check("with no balance column too", unsummed.transactions(account: a.id).found.isEmpty)
    let payments = "Data;Descricao;Valor;Saldo\n01-12-2026;SALDO FINAL;-2,00;97,00\n02-12-2026;LOJA SALDO ANTERIOR;-1,00;96,00\n03-12-2026;TOTAL;-1,00;95,00\n"
    check("a payment with a balance's words is kept", rows(Data(payments.utf8)).count == 3)
}

/// A vending machine takes 1,00 and gives 0,60 back; a later file shows only 0,40.
private func replacedChecks(_ check: (String, Bool) -> Void) {
    let a = Account(name: "A", kind: .current, openingCents: 10_000)
    func row(_ date: String, _ text: String, _ cents: Int, pending: Bool = false) -> Transaction {
        Transaction(accountID: a.id, date: Statement.date(date)!, text: text, cents: cents, pending: pending)
    }
    func statement(_ lines: [String]) -> Statement {
        Statement(Data((["Data;Descricao;Valor;Saldo"] + lines).joined(separator: "\n").utf8))!
    }
    func vault(_ rows: [Transaction]) -> VaultData {
        var d = VaultData.starter(); d.accounts = [a]; d.merge(rows); return d
    }
    func asked(_ d: VaultData, _ file: [Transaction]) -> [Replacement] { d.replacements(in: file, account: a.id) }
    func take(_ d: inout VaultData, _ file: [Transaction], _ answer: ReplacementAnswer? = nil) -> Merged {
        let answers = answer.map { x in Dictionary(uniqueKeysWithValues: asked(d, file).map { ($0.id, x) }) } ?? [:]
        return d.merge(file, into: a.id, keepingTodaysBalance: true, answers: answers)
    }

    check("refund words are not part of the merchant",
          ["DEVOLUCAO MAQUINA ALFA", "Estorno maquina alfa", "DEV. MAQUINA ALFA", "DEV.MAQUINA ALFA", "MAQUINA ALFA REEMBOLSO",
           "ANULAÇÃO MAQUINA ALFA", "CREDITO MAQUINA ALFA"].allSatisfy { $0.refundlessMerchantKey == "MAQUINA ALFA".merchantKey }
          && "DEVESA ALFA".refundlessMerchantKey == "DEVESA ALFA".merchantKey && "123".refundlessMerchantKey == "123")

    let firstFile = statement(["01-12-2026;MAQUINA ALFA;-1,00;99,00", "01-12-2026;DEVOLUCAO MAQUINA ALFA;0,60;99,60",
                               "04-12-2026;PADARIA INVENTADA;-3,00;96,60"])
    let secondFile = statement(["01-12-2026;MAQUINA ALFA;-0,40;99,60", "04-12-2026;PADARIA INVENTADA;-3,00;96,60"])
    let first = firstFile.read(account: a.id).rows.map(\.transaction)
    var second: [Transaction] { secondFile.read(account: a.id).rows.map(\.transaction) }
    var start = vault(first)
    start.transactions[0].note = "a note"; start.transactions[0].categoryID = categoryID("Leisure", start)
    start.transactions[1].note = "another"
    let balance = start.balance(a)

    let found = asked(start, second)
    check("a payment and its return, replaced by one, is asked about", found.count == 1 && found[0].charge.cents == -100
          && found[0].refund.cents == 60 && found[0].row.cents == -40 && found[0].id == start.transactions[0].id
          && asked(start, second).map(\.id) == found.map(\.id))

    var d = start
    let held = take(&d, second)
    check("an unanswered row is held back", held.held == 1 && held.added == 0 && d.transactions.count == 3 && d.sections.isEmpty)

    d = start
    let swapped = take(&d, second, .swap)
    let one = d.transactions.first { $0.id == found.first?.id }
    check("swapping keeps category, notes and balance", swapped.replaced == 1 && swapped.added == 0 && d.transactions.count == 2
          && one?.cents == -40 && one?.text == "MAQUINA ALFA" && one?.categoryID == categoryID("Leisure", d)
          && one?.note == "a note; another" && d.balance(a) == balance && d.accounts[0].openingCents == 10_000)
    let after = d.transactions
    let again1 = take(&d, first), again2 = take(&d, second), plain = d.merge(first)
    check("after swapping, neither file adds anything", again1.added == 0 && again2.added == 0 && plain == 0
          && asked(d, first).isEmpty && asked(d, second).isEmpty && d.transactions == after)
    let oldCheck = d.check(firstFile, account: a.id), newCheck = d.check(secondFile, account: a.id)
    check("both files still match", oldCheck.matches && oldCheck.replaced.isEmpty && newCheck.matches && newCheck.replaced.isEmpty)
    let data = try? JSONDecoder().decode(VaultData.self, from: JSONEncoder().encode(d))
    var reopened = data ?? VaultData()
    check("the replaced rows are remembered in the file", data?.sections.keys == ["import"] && reopened.merge(first) == 0)
    d.transactions.removeAll { $0.id == one?.id }
    check("what is kept for a deleted row counts for nothing", d.merge(first) == 2)

    // Dated later than the rows it replaces, and outside the first file's days.
    let shortFile = statement(["01-12-2026;MAQUINA ALFA;-1,00;99,00", "01-12-2026;DEVOLUCAO MAQUINA ALFA;0,60;99,60"])
    let laterFile = statement(["01-12-2026;OUTRA;-1,00;99,00", "03-12-2026;MAQUINA ALFA;-0,40;98,60"])
    d = vault(shortFile.read(account: a.id).rows.map(\.transaction) + [row("01-12-2026", "OUTRA", -100)])
    _ = take(&d, laterFile.read(account: a.id).rows.map(\.transaction), .swap)
    let short = d.check(statement(["01-12-2026;OUTRA;-1,00;99,00", "01-12-2026;MAQUINA ALFA;-1,00;98,00",
                                   "01-12-2026;DEVOLUCAO MAQUINA ALFA;0,60;98,60"]), account: a.id)
    check("a replacement dated later keeps the old file matching", d.transactions.count == 2 && short.matches)

    d = start
    let kept = take(&d, second, .keepAll)
    let keptFirst = take(&d, first), keptSecond = take(&d, second)
    check("keeping all three, neither file adds again", kept.added == 1 && d.transactions.count == 4 && keptFirst.added == 0
          && keptSecond.added == 0 && keptSecond.held == 0 && asked(d, second).isEmpty)
    var there = d.check(secondFile, account: a.id)
    check("the check offers the swap when the one is already here", there.replaced.count == 1 && there.extra.count == 2)
    let stays = d.transactions.first { $0.cents == -40 }?.id
    if let r = there.replaced.first { d.replace(r); d.replace(r) }
    there = d.check(secondFile, account: a.id)
    check("then the two go", d.transactions.count == 2 && d.balance(a) == balance && there.matches
          && d.transactions.contains { $0.id == stays && $0.note == "a note; another" && $0.categoryID == categoryID("Leisure", d) }
          && d.check(firstFile, account: a.id).matches && d.merge(first) == 0 && d.merge(second) == 0)

    d = start
    let missing = d.check(secondFile, account: a.id)
    check("the check offers the swap when the one is missing", missing.replaced.count == 1 && missing.missing.count == 1)
    if let r = missing.replaced.first { d.replace(r) }
    check("swapping from the check", d.transactions.count == 2 && d.balance(a) == balance && d.check(secondFile, account: a.id).matches
          && d.check(firstFile, account: a.id).matches)

    func quietAbout(_ d: VaultData, _ lines: [String]) -> Bool {
        let s = statement(lines)
        return asked(d, s.read(account: a.id).rows.map(\.transaction)).isEmpty && d.check(s, account: a.id).replaced.isEmpty
    }
    check("both rows in the file: no question", quietAbout(start, ["01-12-2026;MAQUINA ALFA;-1,00;", "01-12-2026;DEVOLUCAO MAQUINA ALFA;0,60;",
                                                                  "01-12-2026;MAQUINA ALFA;-0,40;"]))
    check("only one row missing: no question", quietAbout(start, ["01-12-2026;MAQUINA ALFA;-1,00;", "01-12-2026;MAQUINA ALFA;-0,40;"])
          && quietAbout(start, ["01-12-2026;DEVOLUCAO MAQUINA ALFA;0,60;", "01-12-2026;MAQUINA ALFA;-0,40;"]))
    let without = start.check(statement(["01-12-2026;OUTRA;-2,00;", "04-12-2026;PADARIA INVENTADA;-3,00;"]), account: a.id)
    check("neither row nor their sum: listed, with no swap", without.extra.map(\.cents) == [-100, 60] && without.replaced.isEmpty)
    check("another merchant or sum: no question", quietAbout(start, ["01-12-2026;MAQUINA BETA;-0,40;"])
          && quietAbout(start, ["01-12-2026;MAQUINA ALFA;-0,50;"]))
    check("the file must cover both days", quietAbout(start, ["02-12-2026;MAQUINA ALFA;-0,40;"]))
    func spread(_ last: String) -> Int {
        let d = vault([row("01-12-2026", "MAQUINA ALFA", -100), row(last, "MAQUINA ALFA", 60)])
        return asked(d, [row("01-12-2026", "MAQUINA ALFA", -40), row(last, "OUTRA", -1)]).count
    }
    check("all three within 5 days", spread("06-12-2026") == 1 && spread("07-12-2026") == 0)

    d = vault([row("01-12-2026", "MAQUINA ALFA", -100, pending: true), row("01-12-2026", "DEVOLUCAO MAQUINA ALFA", 60, pending: true)])
    let pendingFile = d.transactions
    let wasBalance = d.balance(a)
    let settled = take(&d, [row("01-12-2026", "MAQUINA ALFA", -40)], .swap)
    check("pending rows can be replaced", settled.replaced == 1 && d.transactions.count == 1 && !d.transactions[0].isPending
          && d.balance(a) == wasBalance && d.merge(pendingFile) == 0)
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
    // A merchant no rule labels, so that only the steady charges find it.
    var charges = ["01-10-2026", "01-11-2026", "01-12-2026"].map { row($0, "INVENTED BOX", -800) }
    let steady = vault(charges + [wait("03-12-2026", "INVENTED BOX", -900)]).subscriptions(now: now)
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
