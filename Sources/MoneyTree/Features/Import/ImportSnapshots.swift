import MoneyCore
import SwiftUI

/// The balance check and the import that runs it, with invented accounts added to the demo.
@MainActor func importSnapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) {
    store.openDemo()
    func statement(_ rows: [String]) -> Statement {
        Statement(Data((["Data;Descricao;Valor;Saldo"] + rows).joined(separator: "\n").utf8))!
    }
    func account(_ name: String, opening: Int, _ rows: [(String, String, Int)], pending: (String, String, Int)? = nil) -> UUID {
        let a = Account(name: name, kind: .current, openingCents: opening)
        func row(_ r: (String, String, Int), _ isPending: Bool) -> Transaction {
            Transaction(accountID: a.id, date: Statement.date(r.0)!, text: r.1, cents: r.2, pending: isPending)
        }
        store.change { d in
            d.accounts.append(a)
            d.transactions += rows.map { row($0, false) }
            if let pending { d.transactions.append(row(pending, true)) }
        }
        return a.id
    }

    // Every kind of finding: the start is 0,40 too high, one row is missing, one is still pending,
    // one is only in the app, one cannot be read and so the file's balance does not add up.
    let faulty = statement(["01-12-2026;LOJA ALFA;-1,00;99,00", "01-12-2026;FOTOCOPIAS;-0,40;98,60",
                            "02-12-2026;PADARIA INVENTADA;-3,00;95,60", "02-12-2026;LOJA BETA;-10,50;85,10",
                            "??;LOJA ZETA;-2,00;83,10", "03-12-2026;LOJA GAMA;-0,50;82,60", "03-12-2026;REEMBOLSO;10,00;92,60"])
    let findings = account("Example with faults", opening: 10_040,
                           [("01-12-2026", "LOJA ALFA", -100), ("01-12-2026", "FOTOCOPIAS", -40), ("03-12-2026", "LOJA GAMA", -50),
                            ("03-12-2026", "REEMBOLSO", 1_000), ("03-12-2026", "LOJA DELTA", -500)],
                           pending: ("02-12-2026", "LOJA BETA", -1_000))

    let good = statement(["01-12-2026;LOJA ALFA;-1,00;99,00", "02-12-2026;LOJA BETA;-2,00;97,00"])
    let matching = account("Example that matches", opening: 10_000,
                           [("01-12-2026", "LOJA ALFA", -100), ("02-12-2026", "LOJA BETA", -200)])

    let partly = statement(["01-12-2026;LOJA ALFA;-1,00;99,00", "??;LOJA ZETA;-2,00;97,00", "02-12-2026;LOJA BETA;-3,00;94,00"])
    let imported = account("Example imported", opening: 10_040, [])
    store.change { $0.merge(partly.transactions(account: imported).found) }

    // Before the columns are confirmed: some rows are older than the account, two cannot be read.
    let mapped = statement(["05-12-2026;LOJA ALFA;-1,00;99,00", "06-12-2026;CAF\u{FFFD} INVENTADO;-3,00;96,00",
                            "??;LOJA ZETA;-2,00;94,00", "08-12-2026;LOJA BETA;-10,50;83,50",
                            "10-12-2026;LOJA GAMA;-0,50;83,00", "11-12-2026;LOJA DELTA;abc;83,00",
                            "12-12-2026;REEMBOLSO;10,00;93,00", "13-12-2026;LOJA EPSILON;-4,00;89,00"])
    let unimported = account("Example to import", opening: 10_000, [("10-12-2026", "LOJA GAMA", -50)])

    // A payment and its return that the file has as one.
    let netted = statement(["05-12-2026;MAQUINA INVENTADA;-0,40;99,60", "06-12-2026;PADARIA INVENTADA;-3,00;96,60"])
    let vending = account("Example replaced", opening: 10_000,
                          [("05-12-2026", "MAQUINA INVENTADA", -100), ("05-12-2026", "DEVOLUCAO MAQUINA INVENTADA", 60)])

    // Rows the app has under another wording: one cut short, one read badly.
    let reworded = statement(["07-12-2026;SUPERMERCADO INVENTADO LISBOA;-12,30;87,70",
                              "08-12-2026;CAFÉ INVENTADO;-1,20;86,50"])
    let twice = account("Example reworded", opening: 10_000,
                        [("07-12-2026", "SUPERMERCADO INVENT", -1_230), ("08-12-2026", "CAF\u{FFFD} INVENTADO", -120)])

    for dark in [false, true] {
        let suffix = dark ? " dark" : ""
        shot(onPaper(CheckSheet(statement: faulty, account: findings), store), "Check findings" + suffix, NSSize(width: 720, height: 560), dark)
        shot(onPaper(CheckSheet(statement: faulty, account: findings, height: 1100), store), "Check findings full" + suffix, NSSize(width: 720, height: 1100), dark)
        shot(onPaper(CheckSheet(statement: good, account: matching), store), "Check matching" + suffix, NSSize(width: 720, height: 560), dark)
        shot(onPaper(ImportSheet(statement: partly, account: imported, result: "Added 2. 0 were already here."), store),
             "Import result" + suffix, NSSize(width: 640, height: 420), dark)
        shot(onPaper(ImportSheet(statement: mapped, account: unimported).fixedSize(horizontal: false, vertical: true), store),
             "Import preview" + suffix, NSSize(width: 640, height: 800), dark)
        shot(onPaper(ImportSheet(statement: netted, account: vending).fixedSize(horizontal: false, vertical: true), store),
             "Import replaced" + suffix, NSSize(width: 640, height: 500), dark)
        shot(onPaper(ImportSheet(statement: reworded, account: twice).fixedSize(horizontal: false, vertical: true), store),
             "Import same payment" + suffix, NSSize(width: 640, height: 560), dark)
    }
}
