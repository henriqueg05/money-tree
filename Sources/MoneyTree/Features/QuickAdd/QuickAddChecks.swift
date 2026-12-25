import Foundation
import MoneyCore

/// Quick add over invented accounts and lines, and over a demo store, which is never written.
@MainActor func quickAddChecks(in dir: URL, _ check: (String, Bool) -> Void) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Lisbon")!
    let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: 12))!
    let bank = Account(name: "Invented Bank", kind: .current), cash = Account(name: "Carteira", kind: .cash)
    let save = Account(name: "Poupança", kind: .savings)
    let accounts = [bank, save, cash]
    func parse(_ raw: String, _ list: [Account]? = nil) -> QuickEntry? {
        QuickEntry.parse(raw, accounts: list ?? accounts, now: now, calendar: calendar)
    }
    func reads(_ raw: String, _ cents: Int, _ text: String, _ account: Account, daysBack: Int = 0) -> Bool {
        guard let e = parse(raw) else { return false }
        return e.cents == cents && e.text == text && e.accountID == account.id
            && e.date == calendar.date(byAdding: .day, value: -daysBack, to: now)!
    }

    check("quick add: \"4,50 cafe\" is money out of the first account today", reads("4,50 cafe", -450, "cafe", bank))
    check("quick add: \"ontem 12 almoco dinheiro\" is yesterday's cash", reads("ontem 12 almoco dinheiro", -1_200, "almoco", cash, daysBack: 1))
    check("quick add: day words ignore case and accents", reads("ANTEONTEM Pão 2", -200, "Pão", bank, daysBack: 2)
          && reads("Hoje 3 pao", -300, "pao", bank) && reads("yesterday 3 bread cash", -300, "bread", cash, daysBack: 1))
    check("quick add: a leading + is money in", reads("+20 prenda", 2_000, "prenda", bank) && reads("+ 20 prenda", 2_000, "prenda", bank))
    check("quick add: the number with decimals or a euro sign is the amount", reads("2 cafes 4,50", -450, "2 cafes", bank)
          && reads("2 cafes 4 €", -400, "2 cafes", bank) && reads("2 cafes €4", -400, "2 cafes", bank)
          && reads("cafe 2 3", -200, "cafe 3", bank))
    check("quick add: an account is picked by its name", reads("10 poupanca oferta", -1_000, "oferta", save)
          && reads("invented bank 5 taxa", -500, "taxa", bank) && reads("5 cafe carteira", -500, "cafe", cash))
    check("quick add: without a cash account the word stays", parse("5 cafe dinheiro", [bank])?.text == "cafe dinheiro")
    check("quick add: no amount, a zero, no words or no account reads as nothing",
          ["", "cafe", "0 cafe", "0,00 cafe", "4,50", "4,50 €", "ontem 12 dinheiro"].allSatisfy { parse($0) == nil }
          && parse("4,50 cafe", []) == nil)

    let service = TestRun.name("quickadd")
    defer { TestRun.removeSettings("quickadd") }
    let defaults = UserDefaults(suiteName: service)!
    let store = Store(bank: QuietBank(), defaults: defaults,
                      vault: Vault(url: dir.appendingPathComponent("quickadd.vault"), service: service))
    store.openDemo() // held in memory, nothing is written

    check("quick add: the balance is hidden by default", !MenuBarBalance.isOn(defaults)
          && MenuBarBalance.text(store, on: MenuBarBalance.isOn(defaults)) == nil)
    check("quick add: the balance shown counts pending rows",
          MenuBarBalance.text(store, on: true) == store.money(store.data.cashCents))
    store.hideAmounts = true
    check("quick add: hidden amounts hide the balance", MenuBarBalance.text(store, on: true) == nil)
    store.hideAmounts = false
    store.hideFromCapture = true
    check("quick add: hiding from screen capture hides the balance", MenuBarBalance.text(store, on: true) == nil)
    store.hideFromCapture = false

    let count = store.data.transactions.count, before = store.data.cashCents
    let card = store.quickAdd("4,50 cafe")
    check("quick add: a current account's row is added as pending", card?.isPending == true
          && store.data.transactions.count == count + 1 && store.data.cashCents == before - 450)
    check("quick add: the category comes from the rules",
          card?.categoryID != nil && card?.categoryID == categoryID("Eating out", store.data))
    check("quick add: a cash row is not pending", store.quickAdd("2 pao dinheiro")?.isPending == false)
    check("quick add: a long number is hidden", store.quickAdd("3 ref 123456789012")?.text.contains("123456789012") == false)
    if let card {
        var later = store.data
        let booked = Transaction(accountID: card.accountID, date: card.date, text: "COMPRA CAFETARIA INVENTADA", cents: card.cents)
        let rows = later.transactions.count
        check("quick add: a statement settles the pending row, whatever its text", later.merge([booked]) == 0
              && later.transactions.count == rows && later.transactions.first { $0.id == card.id }?.isPending == false)
    }

    let model = QuickAddModel()
    model.type("7 livro", store)
    model.submit(store)
    check("quick add: Return clears the field and says what was added", model.text(store) == "" && model.added(store)?.cents == -700)
    store.undo()
    check("quick add: once undone, it is no longer said", model.added(store) == nil)
    model.type("8 livro", store)
    model.submit(store)
    model.type("9 livro", store)
    store.lock()
    check("quick add: nothing is shown while locked", model.text(store) == "" && model.added(store) == nil
          && MenuBarBalance.text(store, on: true) == nil)
    check("quick add: nothing is added while locked", store.quickAdd("4,50 cafe") == nil && store.data.transactions.isEmpty)
    store.openDemo()
    check("quick add: what was typed before a lock is gone", model.text(store) == "" && model.added(store) == nil)
}
