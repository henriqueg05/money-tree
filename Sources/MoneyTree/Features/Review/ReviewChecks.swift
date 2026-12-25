import Foundation
import MoneyCore

/// The queue's order, count and total, and that a label and its undo move a merchant out and back.
@MainActor func reviewChecks(in dir: URL, _ check: (String, Bool) -> Void) {
    let day = Statement.date("05-12-2026")!
    let account = Account(name: "Invented", kind: .current)
    func row(_ text: String, _ cents: Int) -> Transaction {
        Transaction(accountID: account.id, date: day, text: text, cents: cents)
    }
    var transfer = row("CONTA INVENTADA", -900)
    transfer.isTransfer = true
    var d = VaultData.starter()
    d.accounts = [account]
    d.transactions = [row("XPTO ALFA", -500), row("XPTO BETA", -100), row("XPTO BETA", -200), row("XPTO BETA", -300),
                      row("XPTO GAMA", -50), row("XPTO GAMA", -60), transfer]
    let all = ["XPTO BETA", "XPTO GAMA", "XPTO ALFA"]
    let queue = d.reviewQueue()
    check("review: most rows first, transfers left out", queue.map(\.id) == all)
    check("review: count and total of a merchant", queue.first?.rows.count == 3 && queue.first?.totalCents == -600)
    check("review: a skipped merchant is passed over", d.reviewQueue(skipping: ["XPTO BETA"]).map(\.id) == ["XPTO GAMA", "XPTO ALFA"])
    check("review: the queue ends", d.reviewQueue(skipping: Set(all)).isEmpty)

    let groceries = categoryID("Groceries", d)!
    var used = d
    used.transactions[0].categoryID = groceries
    check("review: the most used label is key 1", used.reviewLabels().first?.id == groceries && used.reviewLabels().count == d.categories.count)

    let service = TestRun.name("review")
    defer { TestRun.removeSettings("review") }
    let store = Store(bank: QuietBank(), defaults: UserDefaults(suiteName: service)!,
                      vault: Vault(url: dir.appendingPathComponent("review.vault"), service: service))
    store.openDemo() // held in memory, nothing is written
    store.change { $0 = d }
    guard let first = store.data.reviewQueue().first else { return check("review: there is a merchant to label", false) }
    store.labelMerchant(first, as: groceries)
    check("review: a label takes the merchant's rows and becomes its rule",
          store.data.reviewQueue().map(\.id) == ["XPTO GAMA", "XPTO ALFA"] && store.data.category(for: "XPTO BETA") == groceries)
    store.undo()
    check("review: undo brings the merchant back",
          store.data.reviewQueue().map(\.id) == all && store.data.category(for: "XPTO BETA") == nil)

    suggestionChecks(store, account, day, check)
    builtInWordChecks(day, check)
    labelAllChecks(in: dir, check)
}

/// What the model is told, what is taken from it, and what is kept of the owner's choices.
@MainActor private func suggestionChecks(_ store: Store, _ account: Account, _ day: Date, _ check: (String, Bool) -> Void) {
    func row(_ text: String, _ cents: Int = -12_345) -> Transaction {
        Transaction(accountID: account.id, date: day, text: text, cents: cents)
    }
    var d = VaultData.starter()
    let shopping = categoryID("Shopping", d)!, leisure = categoryID("Leisure", d)!
    check("suggest: data without these sections reads the defaults", !d.modelIsOff && d.labelCorrections.isEmpty)

    var shop = row("COMPRA XPTO 4821 LOJA 05-12")
    shop.note = "a note"
    d.renameMerchant(of: shop.text, to: "Someone's name")
    let question = d.labelQuestion(for: [shop])
    check("suggest: the prompt is the cleaned name and the direction", question?.prompt == "Merchant: Xpto Loja\nDirection: money out")
    check("suggest: the prompt holds no digits, amounts or dates",
          question.map { !($0.instructions + $0.prompt).contains(where: \.isNumber) } == true)
    check("suggest: a name that is only digits is never asked", d.labelQuestion(for: [row("4821 0099")]) == nil)

    var moved = row("XPTO CONTA")
    moved.isTransfer = true
    let transfers = ["TRF XPTO", "TRANSF XPTO", "XPTO TRANSFERENCIA", "XPTO TRANSFERÊNCIA", "TR-IPS XPTO", "MB WAY XPTO",
                     "COMPRA MBWAY XPTO", "XPTO P2P"].map { row($0) } + [moved]
    check("suggest: a transfer to or from someone is never asked", transfers.allSatisfy { d.labelQuestion(for: [$0]) == nil })
    d.rememberCorrection(for: [transfers[0]], label: leisure)
    check("suggest: nothing is kept for a transfer", d.labelCorrections.isEmpty)

    let ruled = row("CONTINENTE XPTO")
    check("suggest: a rule comes first, without the model",
          d.knownLabel(for: [ruled]) == categoryID("Groceries", d) && d.labelQuestion(for: [ruled]) == nil)
    check("suggest: an answer among the labels is taken", answered(question, InventedModel(answer: "Shopping")) == shopping)
    check("suggest: an answer outside the labels is dropped", answered(question, InventedModel(answer: "Shoping")) == nil)
    check("suggest: no suggestion from a model that is not there",
          answered(question, InventedModel(answer: "Shopping", isAvailable: false)) == nil)
    var off = d
    off.modelIsOff = true
    check("suggest: switched off, the model is not asked and rules still suggest",
          off.labelQuestion(for: [shop]) == nil && off.knownLabel(for: [ruled]) != nil)

    d.rememberCorrection(for: [shop], label: shopping)
    d.rememberCorrection(for: [shop], label: leisure)
    check("suggest: a later choice for the same name replaces the earlier one",
          d.labelCorrections.map(\.label) == [leisure] && d.knownLabel(for: [shop]) == leisure)
    check("suggest: the other direction is another merchant", d.knownLabel(for: [row(shop.text, 500)]) == nil)
    check("suggest: an earlier choice is an example",
          d.labelQuestion(for: [row("XPTO OUTRA")])?.instructions.contains("Xpto Loja, money out: Leisure") == true)
    for letter in "ABCDEFGHIJKLMNOPQRSTUVWXY" { d.rememberCorrection(for: [row("XPTO Q\(letter)")], label: shopping) }
    check("suggest: the newest 20 choices are kept",
          d.labelCorrections.count == 20 && d.labelCorrections.first?.name == "Xpto Qf" && d.labelCorrections.last?.name == "Xpto Qy")
    d.modelIsOff = true
    let back = (try? JSONEncoder().encode(d)).flatMap { try? JSONDecoder().decode(VaultData.self, from: $0) }
    check("suggest: the choices and the switch are saved", back?.labelCorrections == d.labelCorrections && back?.modelIsOff == true)
    var gone = d
    gone.deleteCategory(shopping)
    check("suggest: a choice whose label is deleted is skipped", gone.labelCorrections.isEmpty)

    var later = VaultData.starter()
    try? later.sections.set(["off": JSONValue.bool(true), "more": .int(1)], for: "model")
    try? later.sections.set("another shape", for: "labelCorrections")
    later.modelIsOff = false
    later.rememberCorrection(for: [shop], label: shopping)
    check("suggest: unknown keys and a section that cannot be read stay",
          !later.modelIsOff && later.sections.raw(for: "model") == .object(["off": .bool(false), "more": .int(1)])
          && later.sections.raw(for: "labelCorrections") == .string("another shape"))

    var fresh = d
    fresh.sections = Sections()
    fresh.accounts = [account]
    fresh.transactions = [row("XPTO ALFA"), row("XPTO BETA")]
    store.change { $0 = fresh }
    let queue = store.data.reviewQueue()
    guard queue.count == 2 else { return check("suggest: there are merchants to label", false) }
    store.labelMerchant(queue[0], as: shopping, suggested: shopping)
    check("suggest: accepting the suggestion keeps no correction", store.data.labelCorrections.isEmpty)
    store.labelMerchant(queue[1], as: leisure, suggested: shopping)
    check("suggest: another label than suggested is kept and becomes the rule",
          store.data.labelCorrections.map(\.label) == [leisure] && store.data.category(for: queue[1].rows[0].text) == leisure)
}

/// The fixed merchant words: rules and earlier choices come first, the longest word wins, and nothing is written.
private func builtInWordChecks(_ day: Date, _ check: (String, Bool) -> Void) {
    let account = Account(name: "Invented", kind: .current)
    func row(_ text: String, _ cents: Int = -12_345) -> Transaction {
        Transaction(accountID: account.id, date: day, text: text, cents: cents)
    }
    let d = VaultData.starter()
    let leisure = categoryID("Leisure", d)!
    let samples = [("Groceries", "MAKRO"), ("Eating out", "STARBUCKS"), ("Transport", "CARRIS"), ("Car and rides", "SHELL"),
                   ("Bills", "NOWO"), ("Health", "DENTISTA"), ("Education", "COURSERA"), ("Subscriptions", "ICLOUD"),
                   ("Shopping", "SHEIN"), ("Leisure", "BOOKING"), ("Casino", "BET365"), ("Cash withdrawals", "ATM"),
                   ("Bank fees", "JUROS DEVED")]
    check("words: each category has a word that finds it",
          samples.allSatisfy { categoryID($0.0, d) != nil && d.knownLabel(for: [row($0.1)]) == categoryID($0.0, d) })
    check("words: a word found means the model is not asked", d.labelQuestion(for: [row("MAKRO")]) == nil)
    check("words: income is found by money in", d.knownLabel(for: [row("SALARIO", 100_000)]) == categoryID("Income", d))
    check("words: the tax office counts only for money in",
          d.knownLabel(for: [row("AUTORIDADE TRIBUTARIA", 100_000)]) == categoryID("Income", d)
          && d.knownLabel(for: [row("AUTORIDADE TRIBUTARIA")]) == nil)

    let shortWords = ["BPI CONTA", "TACOS DO ZE", "WOOD FURNITURE", "PUBLICO", "ATMOSFERA", "SPARTAN", "UCIDAL"]
    check("words: a short word does not match a longer word that holds it",
          shortWords.allSatisfy { d.knownLabel(for: [row($0)]) == nil })
    check("words: a short word matches at the start of a word",
          d.knownLabel(for: [row("BP MONTIJO")]) == categoryID("Car and rides", d)
          && d.knownLabel(for: [row("TACO BELL")]) == categoryID("Eating out", d)
          && d.knownLabel(for: [row("BOOKING COM")]) == leisure)
    check("words: the longest word wins across categories", d.knownLabel(for: [row("MEU SUPER BP")]) == categoryID("Groceries", d))

    var owned = d
    owned.rules.append(Rule(contains: "PRIMARK", categoryID: leisure))
    check("words: a rule of the owner's wins over a word",
          owned.knownLabel(for: [row("PRIMARK LISBOA")]) == leisure && d.knownLabel(for: [row("PRIMARK LISBOA")]) == categoryID("Shopping", d))

    var chosen = d
    chosen.rememberCorrection(for: [row("MEU SUPER LOJA")], label: leisure)
    check("words: an earlier choice wins over a word", chosen.knownLabel(for: [row("MEU SUPER LOJA")]) == leisure)

    var renamed = d
    if let i = renamed.categories.firstIndex(where: { $0.name == "Groceries" }) { renamed.categories[i].name = "Mercearia" }
    check("words: a renamed category is skipped", renamed.knownLabel(for: [row("MEU SUPER")]) == nil)
    var billsRenamed = d
    if let i = billsRenamed.categories.firstIndex(where: { $0.role == .bills }) { billsRenamed.categories[i].name = "Contas" }
    check("words: a role category that is renamed is still found", billsRenamed.knownLabel(for: [row("NOWO ENERGIA")]) == categoryID("Bills", d))
    var deleted = d
    deleted.deleteCategory(leisure)
    check("words: a deleted category is skipped", deleted.knownLabel(for: [row("BOOKING COM")]) == nil)
    var noBills = d
    noBills.deleteCategory(categoryID("Bills", d)!)
    check("words: a deleted role category is skipped", noBills.knownLabel(for: [row("NOWO ENERGIA")]) == nil)

    var moved = row("MEU SUPER")
    moved.isTransfer = true
    let rules = d.rules.count, corrections = d.labelCorrections.count
    check("words: a transfer is not labelled by a word", d.knownLabel(for: [moved]) == nil)
    _ = d.knownLabel(for: [row("MAKRO")])
    check("words: nothing is written, no rule and no choice", d.rules.count == rules && d.labelCorrections.count == corrections)
}

/// Stands in for the model on the device, which no check calls.
private struct InventedModel: LocalModel {
    var answer: String
    var isAvailable = true
    func choose(instructions: String, prompt: String, fields: [ModelField]) async throws -> [String: String] {
        Dictionary(uniqueKeysWithValues: fields.map { ($0.name, answer) })
    }
}

/// The checks do not wait, so this does.
private func answered(_ question: LabelQuestion?, _ model: InventedModel) -> UUID? {
    final class Box: @unchecked Sendable { var label: UUID? }
    let box = Box(), done = DispatchSemaphore(value: 0)
    Task.detached {
        box.label = await question?.label(from: model)
        done.signal()
    }
    done.wait()
    return box.label
}
