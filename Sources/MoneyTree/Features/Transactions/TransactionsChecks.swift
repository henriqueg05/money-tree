import CryptoKit
import Foundation
import MoneyCore

/// Each change to transactions and labels can be taken back, and nothing else moves.
@MainActor private func undoChecks(in dir: URL, _ check: (String, Bool) -> Void) {
    let service = TestRun.name("undo")
    let v = Vault(url: dir.appendingPathComponent("undo.vault"), service: service)
    defer { v.deleteKey(); TestRun.removeSettings("undo") }
    let day = Statement.date("05-12-2026")!, older = Statement.date("01-11-2026")!
    let account = Account(name: "Invented", kind: .current, openingCents: 1_000)
    func row(_ text: String, _ cents: Int, _ date: Date) -> Transaction {
        Transaction(accountID: account.id, date: date, text: text, cents: cents)
    }
    let shop = row("COMPRA LOJA INVENTADA", -500, day), cafe = row("CAFE INVENTADO", -90, day)
    var start = VaultData.starter()
    start.accounts = [account]
    start.transactions = [shop, cafe]
    let groceries = categoryID("Groceries", start)!

    do {
        let key = SymmetricKey(size: .bits256), words = Vault.text(for: key)
        try v.save(start, key)
        let store = Store(bank: QuietBank(), defaults: UserDefaults(suiteName: service)!, vault: v)
        store.recover(words)
        // Compared as values: the written form of a dictionary has no fixed order.
        func labels(_ d: VaultData) -> [AnyHashable] {
            [d.transactions, d.rules, d.categories, d.accounts, d.bank?.questions.map(\.id) ?? [],
             d.sections.raw(for: "import"), d.sections.raw(for: "names"), d.sections.raw(for: "results")]
        }
        /// One change, one undo, and all is as before.
        func takesBack(_ what: String, _ act: () -> Void) {
            let before = labels(store.data)
            act()
            let changed = labels(store.data) != before
            store.undo()
            check("undo takes back \(what)", changed && labels(store.data) == before)
        }

        takesBack("a delete") { store.change { $0.transactions.removeAll { $0.id == shop.id } } }
        takesBack("a category given with its rule") { store.setCategory([shop.id], groceries, always: true) }
        takesBack("a rename") { store.renameMerchant(of: shop.text, to: "A Loja") }
        store.setCategory([shop.id], groceries, always: true)
        takesBack("a deleted category") { store.change { $0.deleteCategory(groceries) } }
        takesBack("the count as one result") { store.change { _ = $0.setCountsAsOneResult(true, for: groceries) } }

        takesBack("an import that moved the starting balance") {
            store.change { _ = $0.merge([row("COMPRA ANTIGA INVENTADA", -200, older)], into: account.id,
                                        keepingTodaysBalance: true, answers: [:], same: [:]) }
            check("the import moved the starting balance", store.data.accounts[0].openingCents == 1_200)
        }

        let reworded = [row("COMPRA LOJA INVENTADA LDA PORTO", -500, day)]
        let pairs = store.data.samePayments(in: reworded, account: account.id)
        takesBack("the answer Same") {
            store.change { _ = $0.merge(reworded, into: account.id, keepingTodaysBalance: true,
                                        answers: [:], same: Dictionary(uniqueKeysWithValues: pairs.map { ($0.id, .same) })) }
        }
        check("after that, the same file is asked about again", pairs.count == 1
              && store.data.samePayments(in: reworded, account: account.id).count == 1)

        let charge = row("MAQUINA INVENTADA", -150, day), refund = row("MAQUINA INVENTADA", 50, day)
        store.change { $0.transactions += [charge, refund] }
        let net = [row("MAQUINA INVENTADA", -100, day)]
        let asked = store.data.replacements(in: net, account: account.id)
        takesBack("the answer Swap") {
            store.change { _ = $0.merge(net, into: account.id, keepingTodaysBalance: true,
                                        answers: Dictionary(uniqueKeysWithValues: asked.map { ($0.id, .swap) }), same: [:]) }
        }
        check("the swap had a question to answer", asked.count == 1)

        let question = BankQuestion(existing: cafe.id, row: row("CAFE INVENTADO PORTO", -90, day))
        store.change(by: .account) { $0.bank = BankState(questions: [question]) }
        takesBack("the answer to a bank question") { store.change { $0.answerBankQuestion(question.id, same: false) } }

        // What is not about transactions or labels adds no step, and no undo moves it.
        while true { // empties the history
            let was = labels(store.data)
            store.undo()
            if labels(store.data) == was { break }
        }
        store.change { $0.transactions.removeAll { $0.id == cafe.id } }
        let goal = Goal(name: "Invented goal", targetCents: 100, savedCents: 1, due: day)
        store.change { $0.goals.append(goal) }
        store.change { $0.bank?.lastUpdate = day; $0.lastCopy = day }
        store.change(by: .account) { $0.accounts[0].openingCents = 7_000 }
        store.change(by: .bank) { $0.bank?.consentEnds = day }
        store.undo()
        check("other changes add no step and stay", store.data.transactions.contains { $0.id == cafe.id }
              && store.data.goals == [goal] && store.data.bank?.lastUpdate == day && store.data.bank?.consentEnds == day
              && store.data.lastCopy == day && store.data.accounts[0].openingCents == 7_000)

        store.change { _ = $0.merge([row("COMPRA VELHA INVENTADA", -300, older)], into: account.id,
                                    keepingTodaysBalance: true, answers: [:], same: [:]) }
        store.change(by: .account) { $0.accounts[0].openingCents = 50 }
        store.undo()
        check("a starting balance typed after an import stays", store.data.accounts[0].openingCents == 50
              && !store.data.transactions.contains { $0.text == "COMPRA VELHA INVENTADA" })

        for i in 1...21 { store.change { $0.transactions.append(row("PASSO \(i)", -i, day)) } }
        for _ in 1...25 { store.undo() }
        check("20 steps are kept", store.data.transactions.filter { $0.text.hasPrefix("PASSO") }.map(\.text) == ["PASSO 1"])

        store.change { $0.transactions.removeAll { $0.id == shop.id } }
        store.undo()
        store.flush()
        check("an undo is saved", try v.load(key).transactions.contains { $0.id == shop.id })

        store.change { $0.transactions.removeAll { $0.id == shop.id } }
        store.lock()
        store.recover(words)
        store.undo()
        check("locking clears the history", !store.data.transactions.contains { $0.id == shop.id })

        store.change { $0.transactions.append(shop) }
        store.change(by: .bank) { $0.transactions.append(row("DO BANCO INVENTADA", -1, day)) }
        store.undo()
        check("a bank update with rows clears the history, so none is lost",
              store.data.transactions.contains { $0.id == shop.id }
              && store.data.transactions.contains { $0.text == "DO BANCO INVENTADA" })

        store.change { $0.transactions.removeAll { $0.id == shop.id } }
        store.change(by: .account) { $0.accounts.append(Account(name: "Invented 2", kind: .cash)) }
        store.undo()
        check("a new or removed account clears the history", !store.data.transactions.contains { $0.id == shop.id })

        store.openDemo()
        let demo = store.data.transactions
        store.change { $0.transactions.removeLast() }
        store.undo()
        let inDemo = store.data.transactions == demo
        store.change { $0.transactions.removeLast() }
        store.openDemo()
        let fresh = store.data.transactions
        store.undo()
        check("the demo has its own history, cleared when it opens", inDemo && store.data.transactions == fresh)
        store.lock()
    } catch { check("undo: \(error.localizedDescription)", false) }
}

/// Day groups, filters, the other payments of a merchant, and what the side panel changes.
@MainActor private func listChecks(in dir: URL, _ check: (String, Bool) -> Void) {
    let service = TestRun.name("list")
    let v = Vault(url: dir.appendingPathComponent("list.vault"), service: service)
    defer { v.deleteKey(); TestRun.removeSettings("list") }
    let calendar = Calendar.current
    func at(_ text: String, hour: Int = 12) -> Date {
        calendar.date(bySettingHour: hour, minute: 0, second: 0, of: Statement.date(text)!)!
    }
    let one = Account(name: "Invented 1", kind: .current, openingCents: 0)
    let two = Account(name: "Invented 2", kind: .cash, openingCents: 0)
    var d = VaultData.starter()
    d.accounts = [one, two]
    let groceries = categoryID("Groceries", d)!
    func row(_ text: String, _ cents: Int, _ date: Date, _ account: Account = one, category: UUID? = nil,
             pending: Bool = false) -> Transaction {
        Transaction(accountID: account.id, date: date, text: text, cents: cents, categoryID: category, pending: pending)
    }
    let late = row("COMPRA LOJA INVENTADA 01", -500, at("10-12-2026", hour: 23), category: groceries)
    let early = row("COMPRA LOJA INVENTADA 02", 200, at("10-12-2026", hour: 0), two)
    let waiting = row("CAFE INVENTADO", -90, at("09-12-2026"), pending: true)
    var moved = row("TRF INVENTADA", -1_000, at("30-11-2026"), category: groceries)
    moved.isTransfer = true
    let old = row("COMPRA LOJA INVENTADA 03", -700, at("05-10-2026"), category: groceries)
    let older = row("COMPRA ANTIGA INVENTADA", -40, at("31-12-2025"))
    d.transactions = [old, early, older, waiting, late, moved]
    let kept = Derived(d), now = at("15-12-2026")

    let all = kept.shown(.init())
    check("rows are grouped by day, newest first",
          all.days.map(\.id) == ["10-12-2026", "09-12-2026", "30-11-2026", "05-10-2026", "31-12-2025"].map { calendar.startOfDay(for: at($0)) }
          && all.days.first?.rows.map(\.id) == [late.id, early.id] && all.days.flatMap(\.rows) == all.rows)
    check("each day has the signed sum of its rows", all.days.map(\.cents) == [-300, -90, -1_000, -700, -40])
    check("the shown total is the signed sum", all.cents == -2_130 && all.rows.count == 6)
    check("no rows make no days", kept.shown(.init(search: "NADA DISTO")).days.isEmpty && kept.shown(.init(search: "NADA DISTO")).cents == 0)

    func shows(_ filters: TransactionFilters, _ rows: [Transaction]) -> Bool {
        kept.rows(filters.query(now: now)).map(\.id) == rows.map(\.id)
    }
    func period(_ p: TransactionPeriod) -> TransactionFilters { TransactionFilters(period: p) }
    check("this month and last month", shows(period(.thisMonth), [late, early, waiting]) && shows(period(.lastMonth), [moved]))
    check("the last 3 months are this one and two before", shows(period(.lastThreeMonths), [late, early, waiting, moved, old]))
    check("this year and last year", shows(period(.thisYear), [late, early, waiting, moved, old]) && shows(period(.lastYear), [older]))
    check("one month takes the place of the period",
          shows(TransactionFilters(period: .thisMonth, month: at("15-11-2026")), [moved])
          && TransactionFilters(month: at("15-11-2026")).isOn)
    check("one account", shows(TransactionFilters(account: two.id), [early]))
    check("one category leaves transfers out", shows(TransactionFilters(category: .one(groceries)), [late, old]))
    check("no category leaves transfers out", shows(TransactionFilters(category: .missing), [early, waiting, older]))
    check("pending only", shows(TransactionFilters(onlyPending: true), [waiting]))
    check("amounts are compared without their sign",
          shows(TransactionFilters(from: "2", to: "7,00"), [late, early, old]) && shows(TransactionFilters(from: "-10"), [moved]))
    check("filters combine", shows(TransactionFilters(period: .thisMonth, account: one.id, category: .one(groceries),
                                                      from: "1", search: "loja"), [late]))
    check("the total follows the filters",
          kept.shown(TransactionFilters(period: .thisMonth, from: "1").query(now: now)).cents == -300)
    check("filters are off until one is set", !TransactionFilters().isOn && TransactionFilters(search: "a").isOn
          && TransactionFilters(from: "x").isOn && TransactionFilters(period: .lastYear).isOn)

    check("the other payments of a merchant, newest first", kept.others(like: early).map(\.id) == [late.id, old.id]
          && kept.others(like: older).isEmpty)

    do {
        let key = SymmetricKey(size: .bits256), words = Vault.text(for: key)
        try v.save(d, key)
        let store = Store(bank: QuietBank(), defaults: UserDefaults(suiteName: service)!, vault: v)
        store.recover(words)
        let before = store.transaction(waiting.id)!
        store.setPending(waiting.id, false)
        check("pending turned off remembers the pending row",
              store.transaction(waiting.id)?.isPending == false && store.transaction(waiting.id)?.wasPending == before.sameRowKey)
        store.undo()
        check("and undo takes it back", store.transaction(waiting.id) == before)

        store.setTransfer(late.id, true)
        store.setNote(late.id, "conta 123456789012")
        check("a note hides long numbers", store.transaction(late.id)?.note == "conta •••012")
        store.setNote(late.id, "conta 123456789012") // the same again adds no step
        store.undo()
        check("a saved note is one undo step", store.transaction(late.id)?.note == "" && store.transaction(late.id)?.isTransfer == true)
        store.undo()
        check("the step before it is the one before", store.transaction(late.id)?.isTransfer == false)

        store.lock()
        store.setNote(late.id, "depois")
        store.recover(words)
        check("no note is written after locking", store.transaction(late.id)?.note == "")
        store.lock()
    } catch { check("list: \(error.localizedDescription)", false) }
}

/// What is kept follows each change, and the times with 20 000 invented rows are printed.
@MainActor func transactionsChecks(in dir: URL, _ check: (String, Bool) -> Void) {
    let service = TestRun.name("rows")
    let v = Vault(url: dir.appendingPathComponent("t.vault"), service: service)
    defer { v.deleteKey(); TestRun.removeSettings("rows"); try? FileManager.default.removeItem(at: dir) }

    let store = Store(bank: QuietBank(), defaults: UserDefaults(suiteName: service)!, vault: v)
    store.openDemo()
    let account = store.data.accounts[0]
    let before = (store.derived.netWorthCents, store.derived.month(.now).spent, store.derived.rows(.init()).count)
    store.change { $0.transactions.append(Transaction(accountID: account.id, date: .now, text: "COMPRA INVENTADA NOVA", cents: -123)) }
    check("totals, balances and rows follow each change",
          store.derived.netWorthCents == before.0 - 123 && store.derived.month(.now).spent == before.1 + 123
          && store.derived.rows(.init()).count == before.2 + 1
          && store.derived.balance(account.id).all == store.data.balance(account)
          && store.derived.balance(account.id).booked == store.data.bookedBalance(account)
          && store.derived.rows(.init(search: "INVENTADA NOVA")).count == 1)
    store.lock()
    check("locking drops what was kept", store.derived.rows(.init()).isEmpty)

    // A payment and a part of it given back at the same merchant are linked, with the real cost.
    var r = VaultData()
    let here = Account(name: "Invented 1", kind: .current, openingCents: 0)
    let there = Account(name: "Invented 2", kind: .current, openingCents: 0)
    r.accounts = [here, there]
    let day = Statement.date("05-12-2026")!
    func row(_ text: String, _ cents: Int, _ date: Date, _ account: Account) -> Transaction {
        Transaction(accountID: account.id, date: date, text: text, cents: cents)
    }
    let paid = row("POSTO INVENTADO", -100, day, here)
    let gave = row("POSTO INVENTADO", 60, day, here)
    r.transactions = [paid, gave]
    let pair = r.partialReturns()
    func linkedAs(_ link: PartialReturn?) -> Bool {
        link?.charge == paid.id && link?.refund == gave.id && link?.returnedCents == 60 && link?.costCents == 40
    }
    check("a return the same day links with the real cost", linkedAs(pair[paid.id]) && linkedAs(pair[gave.id]))

    r.transactions = [row("MAQUINA INVENTADA", -150, day, here), row("DEVOLUCAO MAQUINA INVENTADA", 50, day, here)]
    let machine = r.partialReturns()
    check("a return marked DEVOLUCAO links with its payment", machine.count == 2 && machine.values.first?.costCents == 100
          && machine.values.first?.returnedCents == 50)

    let later = Calendar.current.date(byAdding: .day, value: 6, to: day)!
    let earlier = Calendar.current.date(byAdding: .day, value: -1, to: day)!
    let thirtyOne = Calendar.current.date(byAdding: .day, value: 31, to: day)!
    let ninetyOne = Calendar.current.date(byAdding: .day, value: 91, to: day)!
    let unlinked: [(String, [Transaction])] = [
        ("another merchant", [row("POSTO INVENTADO", -100, day, here), row("OUTRO INVENTADO", 60, day, here)]),
        ("another account", [row("POSTO INVENTADO", -100, day, here), row("POSTO INVENTADO", 60, day, there)]),
        ("a return 6 days later", [row("POSTO INVENTADO", -100, day, here), row("POSTO INVENTADO", 60, later, here)]),
        ("a return before the payment", [row("POSTO INVENTADO", -100, day, here), row("POSTO INVENTADO", 60, earlier, here)]),
        ("a transfer", [{ var t = row("POSTO INVENTADO", -100, day, here); t.isTransfer = true; return t }(),
                        row("POSTO INVENTADO", 60, day, here)]),
        ("the whole amount 31 days later", [row("POSTO INVENTADO", -100, day, here), row("POSTO INVENTADO", 100, thirtyOne, here)]),
        ("a marked refund 91 days later", [row("POSTO INVENTADO", -100, day, here), row("DEVOLUCAO POSTO INVENTADO", 60, ninetyOne, here)]),
        ("the same amount back from a person", [row("TRF PESSOA INVENTADA", -100, day, here), row("TRF PESSOA INVENTADA", 100, day, here)]),
    ]
    for (why, rows) in unlinked {
        r.transactions = rows
        check("not linked: \(why)", r.partialReturns().isEmpty)
    }

    let thirty = Calendar.current.date(byAdding: .day, value: 30, to: day)!
    let ninety = Calendar.current.date(byAdding: .day, value: 90, to: day)!
    let twoLater = Calendar.current.date(byAdding: .day, value: 2, to: day)!
    let oneLater = Calendar.current.date(byAdding: .day, value: 1, to: day)!
    let wholePay = row("POSTO INVENTADO", -100, day, here), wholeBack = row("POSTO INVENTADO", 100, thirty, here)
    r.transactions = [wholePay, wholeBack]
    let wholeLinks = r.partialReturns()
    check("the whole amount back links at no cost", wholeLinks[wholePay.id]?.refund == wholeBack.id
          && wholeLinks[wholeBack.id]?.charge == wholePay.id && wholeLinks[wholePay.id]?.costCents == 0)
    let markedPay = row("POSTO INVENTADO", -100, day, here), markedBack = row("DEVOLUCAO POSTO INVENTADO", 60, ninety, here)
    r.transactions = [markedPay, markedBack]
    let markedLinks = r.partialReturns()
    check("a marked refund links within 90 days", markedLinks[markedPay.id]?.refund == markedBack.id
          && markedLinks[markedBack.id]?.costCents == 40)
    let nearerPay = row("POSTO INVENTADO", -300, oneLater, here), samePay = row("POSTO INVENTADO", -100, day, here)
    let twoDaysBack = row("POSTO INVENTADO", 100, twoLater, here)
    r.transactions = [nearerPay, samePay, twoDaysBack]
    let sameWins = r.partialReturns()
    check("the payment of the same amount wins over a nearer one", sameWins[twoDaysBack.id]?.charge == samePay.id)

    let dayAfter = Calendar.current.date(byAdding: .day, value: 1, to: day)!
    let one = row("POSTO INVENTADO", -100, day, here)
    r.transactions = [one, row("POSTO INVENTADO", 40, day, here), row("POSTO INVENTADO", 30, dayAfter, here)]
    let twoReturns = r.partialReturns()
    check("two returns and one payment give one link", twoReturns.count == 2 && twoReturns[one.id]?.returnedCents == 40)

    // Names: the bank's text is read as a name, and the owner's own name replaces it for every row of the merchant.
    let readable: [(String, String)] = [
        ("COMPRA PINGO DOCE PORTO", "Pingo Doce Porto"), ("PAG SERVICOS EDP", "Servicos EDP"),
        ("TRF MB WAY DE MARIA INVENTADA", "Maria Inventada"), ("COMPRA 4321 PADARIA DA ESQUINA", "Padaria da Esquina"),
        ("COMPRA", "Compra"), ("Cafe typed by hand", "Cafe typed by hand"),
    ]
    check("bank text reads as a name, typed text stays", readable.allSatisfy { $0.0.cleanName == $0.1 })
    let shop = Transaction(accountID: account.id, date: .now, text: "COMPRA LOJA INVENTADA 0512", cents: -500)
    let shopAgain = Transaction(accountID: account.id, date: .now, text: "COMPRA LOJA INVENTADA 0612", cents: -700)
    store.change { $0.transactions += [shop, shopAgain] }
    check("both invented rows are one merchant", shop.text.merchantKey == shopAgain.text.merchantKey)
    store.renameMerchant(of: shop.text, to: "A Loja")
    check("a rename shows for every row of the merchant",
          store.derived.name(shop.text) == "A Loja" && store.derived.name(shopAgain.text) == "A Loja")
    check("the bank's text is not changed", store.data.transactions.contains { $0.id == shop.id && $0.text == "COMPRA LOJA INVENTADA 0512" }
          && store.data.transactions.contains { $0.id == shopAgain.id && $0.text == "COMPRA LOJA INVENTADA 0612" })
    let saved = try? JSONDecoder().decode(VaultData.self, from: JSONEncoder().encode(store.data))
    check("the name survives saving and opening", saved?.merchantNames[shop.text.merchantKey] == "A Loja")
    store.renameMerchant(of: shop.text, to: "  ")
    check("an empty name goes back to the clean one", store.derived.name(shop.text) == "Loja Inventada")
    var bare = VaultData()
    bare.transactions = [shop]
    check("no names section shows the clean name", bare.merchantNames.isEmpty && bare.shownName(shop.text) == "Loja Inventada")

    undoChecks(in: dir, check)
    listChecks(in: dir, check)

    var d = VaultData.starter()
    d.accounts = (1...3).map { Account(name: "Invented \($0)", kind: .current, openingCents: 100_000) }
    let shops = ["CONTINENTE", "PINGO DOCE", "LIDL", "SPOTIFY", "NETFLIX", "VODAFONE", "FNAC", "FARMACIA", "CINEMA", "LOJA INVENTADA"]
    let known = shops.map { d.category(for: "COMPRA \($0)") }
    d.transactions = (0..<20_000).map { i in
        Transaction(accountID: d.accounts[i % 3].id, date: Date.now.addingTimeInterval(Double(-i) * 6_000),
                    text: "COMPRA \(shops[i % 10]) \(i % 97)", cents: -(100 + i % 5_000), categoryID: known[i % 10])
    }
    func ms(_ work: () throws -> Void) rethrows -> Int {
        let start = Date.now
        try work()
        return Int(Date.now.timeIntervalSince(start) * 1000)
    }
    do {
        let key = SymmetricKey(size: .bits256)
        let saving = try ms { try v.save(d, key) }
        _ = try v.recover(with: Vault.text(for: key))
        var kept = Derived(VaultData())
        let open = try ms {
            var (data, k) = try v.open()
            _ = v.noteOpened(k)
            _ = data.upgrade()
            kept = Derived(data)
            _ = kept.netWorthCents
            for back in 0..<6 { _ = kept.month(Calendar.current.date(byAdding: .month, value: -back, to: .now)!) }
            _ = kept.charges()
        }
        let list = ms { _ = kept.rows(.init()) }
        let word = "CONTINENTE"
        let typing = (1...word.count).map { n in ms { _ = kept.rows(.init(search: String(word.prefix(n)))) } }.max() ?? 0
        let every = kept.rows(.init())
        var days = 0
        let grouping = ms { days = Derived.days(every).days.count }
        let filters = TransactionFilters(period: .thisMonth, account: d.accounts[0].id, category: known[0].map { .one($0) } ?? .missing,
                                         from: "1", to: "40", search: "COMPRA")
        let filtering = ms { _ = kept.shown(filters.query()) }
        let amount = ms { _ = kept.shown(TransactionFilters(from: "1", to: "40").query()) }
        let merchant = ms { _ = kept.others(like: every[0]) }
        print("measured  20 000 rows: open \(open) ms, first list \(list) ms, slowest search keystroke \(typing) ms, save \(saving) ms")
        print("measured  20 000 rows: group and total \(days) days \(grouping) ms, all filters \(filtering) ms, amount filter \(amount) ms, first panel \(merchant) ms")
        check("20 000 rows open and can be searched", kept.rows(.init(search: word)).count == 2_000)
    } catch { check("20 000 rows: \(error.localizedDescription)", false) }
}
