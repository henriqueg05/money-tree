import Foundation
import MoneyCore

/// The order of the sidebar, where a name leads, and the count beside Transactions.
@MainActor func settingsChecks(_ check: (String, Bool) -> Void) {
    func names(_ group: FeatureGroup) -> [String] { Features.shown.filter { $0.group == group }.map(\.name) }
    check("the sidebar has its groups in order",
          names(.money) == ["Overview", "Transactions", "Accounts", "Month"] && names(.plan) == ["Budgets", "Plan", "Subscriptions", "Goals", "Forecast"]
          && names(.wealth) == ["Investments", "Tax"] && names(.settings) == ["Settings"])
    check("Command 1 to 8 follow the sidebar",
          Features.shown.filter { $0.group != .settings }.compactMap(\.shortcut).map(\.character) == Array("12345678"))
    check("Settings has its sections in order", Features.sections.map(\.name) == ["Categories", "Bank", "Security", "Ask"])

    let shell = Shell(screen: "Security")
    check("a section's name opens Settings there", shell.screen == Shell.settings && shell.section == "Security")
    shell.go("Accounts")
    check("another name opens its own screen", shell.screen == "Accounts" && shell.section == "Security")
    shell.showTransactions(month: nil, category: .missing, onlyPending: true)
    check("a request for Transactions is given out once",
          shell.screen == "Transactions"
          && shell.takeTransactionsRequest() == TransactionsRequest(month: nil, category: .missing, onlyPending: true)
          && shell.takeTransactionsRequest() == nil)
    shell.find()
    shell.sheet = .checkStatement
    shell.forgetRequests()
    check("locking drops what was asked for", shell.sheet == nil && !shell.takeFind() && shell.takeTransactionsRequest() == nil)

    let account = Account(name: "Invented", kind: .current)
    let now = Date(timeIntervalSinceReferenceDate: 803_000_000)
    func row(_ daysAgo: Int, category: UUID? = nil, pending: Bool = false, transfer: Bool = false) -> Transaction {
        var t = Transaction(accountID: account.id, date: Calendar.current.date(byAdding: .day, value: -daysAgo, to: now)!,
                            text: "COMPRA LOJA INVENTADA", cents: -100, categoryID: category, pending: pending)
        t.isTransfer = transfer
        return t
    }
    var d = VaultData.starter()
    d.accounts = [account]
    let label = d.categories[0].id
    check("nothing to decide counts nothing", Derived(d).needsDecision(now: now) == 0)
    d.transactions = [row(1), row(2, category: label), row(3, transfer: true),
                      row(20, category: label, pending: true), row(2, category: label, pending: true)]
    check("rows without a label and pending too long are counted", Derived(d).needsDecision(now: now) == 2)
}
