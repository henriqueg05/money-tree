import AppKit
import MoneyCore
import SwiftUI

/// The list of every merchant: what is proposed, what the owner sets, what Apply writes, stopping,
/// locking and speed.
@MainActor func labelAllChecks(in dir: URL, _ check: (String, Bool) -> Void) {
    let day = Statement.date("05-12-2026")!
    let account = Account(name: "Invented", kind: .current)
    func row(_ text: String, _ cents: Int = -1_000) -> Transaction {
        Transaction(accountID: account.id, date: day, text: text, cents: cents)
    }
    var moved = row("XPTO CONTA")
    moved.isTransfer = true
    var d = VaultData.starter()
    d.accounts = [account]
    // Three known (a rule, an earlier choice, a built-in word) and two unknown.
    d.transactions = [row("XPTO NADA"), row("CONTINENTE XPTO"), row("CONTINENTE XPTO"), row("CONTINENTE XPTO"),
                      row("XPTO ESCOLHA"), row("XPTO ESCOLHA"), row("MAKRO"), row("XPTO ADIVINHA"), row("XPTO ADIVINHA"),
                      row("XPTO ADIVINHA"), row("XPTO ADIVINHA"), moved]
    let groceries = categoryID("Groceries", d)!, leisure = categoryID("Leisure", d)!, shopping = categoryID("Shopping", d)!
    d.rememberCorrection(for: [row("XPTO ESCOLHA")], label: leisure)

    let plan = d.labelPlan(asking: true)
    let ids = plan.list.proposals.map(\.id)
    check("all: every merchant without a label, most rows first, transfers left out",
          ids == ["XPTO ADIVINHA", "CONTINENTE XPTO", "XPTO ESCOLHA", "MAKRO", "XPTO NADA"] && d.waitingMerchantCount() == 5)
    check("all: rules, earlier choices and words come ticked, the rest empty",
          plan.list.proposals.map(\.category) == [nil, groceries, leisure, groceries, nil]
          && plan.list.proposals.map(\.isTicked) == [false, true, true, true, false])
    check("all: the model is asked only about merchants nothing knows",
          plan.questions.map(\.id) == ["XPTO ADIVINHA", "XPTO NADA"] && d.labelPlan(asking: false).questions.isEmpty)
    var off = d
    off.modelIsOff = true
    check("all: switched off, the rest still works",
          off.labelPlan(asking: true).questions.isEmpty && off.labelPlan(asking: true).list == plan.list)

    var list = plan.list
    list.answer(shopping, for: "XPTO ADIVINHA")
    check("all: a model answer is a guess and not ticked",
          list["XPTO ADIVINHA"]?.category == shopping && list["XPTO ADIVINHA"]?.isGuess == true
          && list["XPTO ADIVINHA"]?.isTicked == false)
    list.tickAllGuesses()
    check("all: every guess can be ticked", list["XPTO ADIVINHA"]?.isTicked == true && list.tickedCount == 4 && list.tickedRows == 10)
    list.untickAll()
    check("all: everything can be unticked", list.tickedCount == 0)
    list.setTicked(true, for: "MAKRO")
    list.setTicked(true, for: "XPTO NADA")
    check("all: a tick needs a label", list.tickedCount == 1 && list["XPTO NADA"]?.isTicked == false)
    list.choose(leisure, for: "XPTO NADA")
    check("all: a label the owner picks is ticked", list["XPTO NADA"]?.category == leisure && list["XPTO NADA"]?.isTicked == true)
    list.answer(shopping, for: "XPTO NADA")
    check("all: a later answer does not replace the owner's label", list["XPTO NADA"]?.category == leisure)
    list.choose(nil, for: "XPTO NADA")
    list.answer(shopping, for: "XPTO NADA")
    check("all: nor fill a menu the owner emptied", list["XPTO NADA"]?.category == nil && list["XPTO NADA"]?.isTicked == false)
    list.moveEmptyToEnd()
    check("all: those with nothing go to the end, the rest keep their order",
          list.proposals.map(\.id) == ["XPTO ADIVINHA", "CONTINENTE XPTO", "XPTO ESCOLHA", "MAKRO", "XPTO NADA"]
          && { var l = plan.list; l.moveEmptyToEnd()
               return l.proposals.map(\.id) == ["CONTINENTE XPTO", "XPTO ESCOLHA", "MAKRO", "XPTO ADIVINHA", "XPTO NADA"] }())

    // Apply against doing the same merchant by merchant.
    var full = plan.list
    full.answer(shopping, for: "XPTO ADIVINHA")
    full.tickAllGuesses()
    var atOnce = d, oneByOne = d
    let outcome = atOnce.apply(full)
    for p in full.proposals where p.isTicked {
        let rows = oneByOne.transactions.filter { !$0.isTransfer && $0.categoryID == nil && $0.text.merchantKey == p.id }
        oneByOne.assign(Set(rows.map(\.id)), to: p.category, always: true)
    }
    func rules(_ d: VaultData) -> [String] { d.rules.map { "\($0.contains) \($0.categoryID)" } }
    check("all: Apply gives the same rows and rules as one merchant at a time",
          atOnce.transactions == oneByOne.transactions && rules(atOnce) == rules(oneByOne))
    check("all: Apply says how many were labelled and how many are left",
          outcome == LabelOutcome(labelled: 10, left: 1))
    check("all: nothing is written for an empty one",
          !atOnce.rules.contains { $0.contains == "XPTO NADA" } && atOnce.labelCorrections == d.labelCorrections)

    var none = plan.list
    none.untickAll()
    var same = d
    let nothing = same.apply(none)
    check("all: unticked ones change nothing",
          nothing.labelled == 0 && same.transactions == d.transactions && rules(same) == rules(d))

    var changed = plan.list
    changed.answer(shopping, for: "XPTO ADIVINHA")
    changed.choose(leisure, for: "XPTO ADIVINHA")
    var corrected = d
    _ = corrected.apply(changed)
    check("all: another label than proposed is remembered",
          corrected.labelCorrections.last?.name == "Xpto Adivinha" && corrected.labelCorrections.last?.label == leisure
          && corrected.labelCorrections.count == 2)

    // The data moved on while the list was open.
    var later = d
    later.transactions[6].categoryID = shopping // MAKRO, the only row of its merchant
    later.transactions[1].categoryID = shopping // one of CONTINENTE
    later.transactions[4].isTransfer = true
    later.deleteCategory(leisure)
    let ruleCount = later.rules.count
    let moved2 = later.apply(plan.list)
    check("all: Apply leaves what has a label by now, transfers and deleted labels",
          moved2.labelled == 2 && later.transactions[1].categoryID == shopping && later.transactions[6].categoryID == shopping
          && later.transactions[4].categoryID == nil && later.transactions[5].categoryID == nil)
    check("all: and writes no rule for a merchant with nothing left",
          later.rules.count == ruleCount + 1 && !later.rules.contains { $0.contains == "MAKRO" })

    check("all: Overview offers it from 11 merchants on",
          !VaultData.offersLabelAll(merchants: 10) && VaultData.offersLabelAll(merchants: 11))

    runChecks(in: dir, d, check)
    speedCheck(check)
}

/// The run itself, with a model that answers when the check lets it.
@MainActor private func runChecks(in dir: URL, _ d: VaultData, _ check: (String, Bool) -> Void) {
    let service = TestRun.name("labelall")
    defer { TestRun.removeSettings("labelall") }
    let store = Store(bank: QuietBank(), defaults: UserDefaults(suiteName: service)!,
                      vault: Vault(url: dir.appendingPathComponent("labelall.vault"), service: service))
    func open() { store.openDemo(); store.change { $0 = d } } // held in memory, nothing is written
    func wait(_ done: () -> Bool) -> Bool {
        let end = Date.now.addingTimeInterval(20)
        while !done(), Date.now < end { RunLoop.main.run(until: Date.now.addingTimeInterval(0.01)) }
        return done()
    }
    let leisure = categoryID("Leisure", d)!, shopping = categoryID("Shopping", d)!

    open()
    var model = GatedModel()
    let run = LabelAllRun()
    run.start(store, model: model)
    guard wait({ model.gate.asked == 1 }) else { return check("all: the run asks the model", false) }
    let order = run.list?.proposals.map(\.id)
    check("all: the list is there while the model is asked", run.running && run.toAsk == 2 && order?.first == "XPTO ADIVINHA")
    run.edit { $0.choose(leisure, for: "XPTO ADIVINHA") }
    model.gate.open()
    check("all: the run ends", wait { !run.running })
    check("all: an answer arriving after the owner's choice is not used",
          run.list?["XPTO ADIVINHA"]?.category == leisure && run.list?["XPTO NADA"]?.category == shopping
          && run.list?["XPTO NADA"]?.isTicked == false)
    check("all: nothing is saved before Apply", store.data.transactions == d.transactions && store.data.rules == d.rules)
    run.apply(store)
    check("all: Apply drops the list and tells the outcome", run.list == nil && run.outcome(store) == LabelOutcome(labelled: 10, left: 1))
    store.undo()
    check("all: one undo takes all of it back",
          store.data.transactions == d.transactions && store.data.rules == d.rules
          && store.data.labelCorrections == d.labelCorrections)
    check("all: the outcome goes once the data changes", run.outcome(store) == nil)

    open()
    model = GatedModel()
    run.start(store, model: model)
    guard wait({ model.gate.asked == 1 }) else { return check("all: the run asks the model again", false) }
    run.stop()
    check("all: Stop cancels the request and keeps the list", wait { model.gate.cancelled == 1 } && !run.running)
    model.gate.open()
    RunLoop.main.run(until: Date.now.addingTimeInterval(0.3))
    check("all: after Stop nothing more is asked or applied",
          model.gate.asked == 1 && run.list?["XPTO ADIVINHA"]?.category == nil && run.list?.proposals.last?.id == "XPTO NADA")

    open()
    model = GatedModel()
    run.start(store, model: model)
    guard wait({ model.gate.asked == 1 }) else { return check("all: the run asks the model before locking", false) }
    store.lock()
    check("all: locking drops the list at once", run.list == nil && !run.running && !run.preparing)
    check("all: and cancels the run", wait { model.gate.cancelled == 1 } && model.gate.asked == 1 && run.list == nil)

    open()
    run.start(store, model: GatedModel())
    store.lock()
    RunLoop.main.run(until: Date.now.addingTimeInterval(0.5))
    check("all: locking while the list is built leaves nothing", run.list == nil && !run.preparing)

    open()
    store.change { $0.modelIsOff = true }
    model = GatedModel()
    run.start(store, model: model)
    check("all: without the model the list still comes",
          wait { run.list != nil } && !run.running && run.withoutModel && model.gate.asked == 0
          && run.list?.tickedCount == 3 && run.list?.proposals.last?.id == "XPTO NADA")
    run.drop()

    // Asked for while the screen shows one merchant at a time, as from Overview or Transactions.
    open()
    store.change { $0.modelIsOff = true }
    let shell = Shell(screen: "Review")
    _ = NSApplication.shared
    let shown = LabelAllRun()
    let screen = ReviewScreen(model: GatedModel(), run: shown).environmentObject(store).environmentObject(shell)
    let window = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 1000, height: 700), styleMask: [.titled],
                          backing: .buffered, defer: false)
    window.contentView = NSHostingView(rootView: screen)
    window.contentView?.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date.now.addingTimeInterval(0.2))
    shell.showLabelSuggestions()
    let came = wait { shown.list != nil }
    RunLoop.main.run(until: Date.now.addingTimeInterval(0.3))
    check("all: asking for the list from elsewhere opens it and it stays", came && shown.list != nil && !shell.labelAllRequested)
    store.lock()
    check("all: locking drops the list of an open screen", shown.list == nil)
    window.contentView = nil
}

/// 1 500 invented merchants, a third of them known by a rule.
@MainActor private func speedCheck(_ check: (String, Bool) -> Void) {
    let account = Account(name: "Invented", kind: .current)
    let day = Statement.date("05-12-2026")!
    let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
    var d = VaultData.starter()
    d.accounts = [account]
    for n in 0..<1_500 {
        let code = "QQ\(letters[n / 676])\(letters[n / 26 % 26])\(letters[n % 26])"
        let text = (n % 3 == 0 ? "CONTINENTE " : "") + code + " INVENTADA"
        for i in 0..<4 { d.transactions.append(Transaction(accountID: account.id, date: day, text: "\(text) \(i)", cents: -100)) }
    }
    let shopping = categoryID("Shopping", d)!
    let ruleCount = d.rules.count
    let start = Date.now
    var plan = d.labelPlan(asking: true)
    let built = Date.now.timeIntervalSince(start)
    for q in plan.questions { plan.list.answer(shopping, for: q.id) }
    plan.list.tickAllGuesses()
    let beforeApply = Date.now
    let outcome = d.apply(plan.list)
    let applied = Date.now.timeIntervalSince(beforeApply)
    print(String(format: "      1 500 merchants: list %.2f s, apply %.2f s", built, applied))
    check("all: 1 500 merchants are listed and labelled",
          plan.list.proposals.count == 1_500 && plan.questions.count == 1_000 && outcome == LabelOutcome(labelled: 6_000, left: 0)
          && d.rules.count == ruleCount + 1_500 && d.transactions.allSatisfy { $0.categoryID != nil })
    check("all: and quickly enough", built < 20 && applied < 10)
}

/// Answers "Shopping" once opened, and notes a request that was cancelled.
private struct GatedModel: LocalModel {
    final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var state = (asked: 0, cancelled: 0, isOpen: false)
        private func with<T>(_ body: (inout (asked: Int, cancelled: Int, isOpen: Bool)) -> T) -> T {
            lock.lock(); defer { lock.unlock() }
            return body(&state)
        }
        var asked: Int { with { $0.asked } }
        var cancelled: Int { with { $0.cancelled } }
        var isOpen: Bool { with { $0.isOpen } }
        func ask() { with { $0.asked += 1 } }
        func cancel() { with { $0.cancelled += 1 } }
        func open() { with { $0.isOpen = true } }
    }

    let gate = Gate()
    let isAvailable = true

    func choose(instructions: String, prompt: String, fields: [ModelField]) async throws -> [String: String] {
        gate.ask()
        do {
            while !gate.isOpen { try await Task.sleep(for: .milliseconds(5)) }
        } catch {
            gate.cancel()
            throw error
        }
        return Dictionary(uniqueKeysWithValues: fields.map { ($0.name, "Shopping") })
    }
}
