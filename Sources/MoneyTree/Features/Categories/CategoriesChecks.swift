import Foundation
import MoneyCore

/// Which category a description gets, and editing categories. Invented rows.
func categoriesChecks(_ check: (String, Bool) -> Void) {
    let d = VaultData.starter()
    check("longest rule wins", d.category(for: "UBER EATS PORTO") == categoryID("Eating out", d))
    matchingChecks(check)
    editingChecks(check)
}

private func matchingChecks(_ check: (String, Bool) -> Void) {
    let d = VaultData.starter()
    func goes(_ text: String, _ name: String?) -> Bool { d.category(for: text) == name.flatMap { categoryID($0, d) } }

    var e = d
    e.rules += [Rule(contains: "ANDANTE METRO PORTO", categoryID: categoryID("Leisure", d)!),
                Rule(contains: "ANDANTE METRO DO PORT", categoryID: categoryID("Health", d)!)]
    check("a rule for exactly this merchant beats longer ones", e.category(for: "ANDANTE METRO DO PORTO") == categoryID("Leisure", d))
    e.rules.append(Rule(contains: "ANDANTE METRO PORTO", categoryID: categoryID("Other", d)!))
    check("the latest exact rule wins", e.category(for: "ANDANTE METRO DO PORTO") == categoryID("Other", d))
    check("short rules match whole words", goes("COMPRA BAR EXEMPLO", "Eating out") && goes("BARBEARIA X", nil)
          && goes("MEO 123", "Bills") && goes("ROMEO X", nil) && goes("REST X", "Eating out") && goes("RESTELO X", nil))
    check("every occurrence is tried", goes("BARBEARIA DO BAR", "Eating out"))
    check("long rules match the start of a word", goes("MCDONALDS PORTO", "Eating out") && goes("XMCDONALD", nil))
    check("rules with dots match", goes("LEV.ATM 1234", "Cash withdrawals") && goes("I.SELO OP.BANC.", "Bank fees"))
    check("instant transfer to a known merchant", goes("TR-IPS-BETCLIC", "Casino"))
    check("transfers to people", goes("TR-IPS-MARIA INVENTADA SILVA", "People") && goes("TRF 0123456 01234567890", "People")
          && goes("TRF.P/ JOAO INVENTADO", "People"))
    let seeded = [("COMPRA PADARIA EXEMPLO", "Eating out"), ("COMPRA BETANO", "Casino"), ("COM SERV ESTR 1234", "Bank fees"),
                  ("DISPONIB. CARTAO DEBITO 1234", "Bank fees"), ("CRED.DIV. 1234 NLD", "Income"), ("DEVOL. X VENDING", "Eating out"),
                  ("MGAM QUOTAS QA", "Bills")]
    check("starter rules", seeded.allSatisfy { goes($0.0, $0.1) })
    var blank = d; blank.rules = [Rule(contains: " ", categoryID: categoryID("Other", d)!)]
    check("an empty rule matches nothing", blank.category(for: "ANYTHING") == nil)
}

private func editingChecks(_ check: (String, Bool) -> Void) {
    var d = VaultData.starter()
    let account = Account(name: "A", kind: .current), day = Statement.date("05-12-2026")!
    let other = categoryID("Other", d)!, leisure = categoryID("Leisure", d)!
    d.accounts = [account]
    let start: [UUID?] = [nil, nil, leisure]
    d.transactions = start.map { Transaction(accountID: account.id, date: day, text: "LOJA INVENTADA", cents: -100, categoryID: $0) }
    d.assign([d.transactions[0].id], to: other, always: true)
    check("always fills only rows without a category", d.transactions.map(\.categoryID) == [other, other, leisure]
          && d.category(for: "LOJA INVENTADA") == other)
    d.deleteCategory(other)
    check("deleting a category keeps its rows", d.transactions.map(\.categoryID) == [nil, nil, leisure]
          && categoryID("Other", d) == nil && !d.rules.contains { $0.categoryID == other })

    let added = d.addCategory(name: " Pets ", symbol: "pawprint", tax: nil)
    let twice = d.addCategory(name: "péts", symbol: "x", tax: nil), empty = d.addCategory(name: "  ", symbol: "x", tax: nil)
    let taken = d.updateCategory(leisure, name: "Pets", symbol: "x", tax: nil)
    check("category names are unique", added != nil && twice == nil && empty == nil && !taken)

    let income = categoryID("Income", d)!, bills = categoryID("Bills", d)!
    let first = d.updateCategory(income, name: "Money in", symbol: "x", tax: nil)
    let second = d.updateCategory(bills, name: "Utilities", symbol: "x", tax: nil)
    d.transactions = [("01-10-2026", -1_000), ("01-11-2026", -1_400), ("01-12-2026", -1_000)].map {
        Transaction(accountID: account.id, date: Statement.date($0.0)!, text: "LUZ INVENTADA", cents: $0.1, categoryID: bills)
    }
    d.transactions.append(Transaction(accountID: account.id, date: day, text: "Y", cents: -500, categoryID: income))
    d.transactions.append(Transaction(accountID: account.id, date: day, text: "Z", cents: 900, categoryID: income))
    // Money in under Income never reduces spending, whatever the category is called.
    check("renamed categories keep their roles", first && second && d.spentByCategory(day)[income] == 500
          && d.subscriptions(now: day).contains { $0.key == "LUZ INVENTADA" })
}
