import Foundation
import MoneyCore

/// Questions read by rules and by a stand-in for the model, and figures that equal their rows.
@MainActor func askChecks(in dir: URL, _ check: (String, Bool) -> Void) {
    let now = Statement.date("15-12-2026")!
    let account = Account(name: "Invented", kind: .current)
    var d = VaultData.starter()
    d.accounts = [account]
    let eating = categoryID("Eating out", d)!, groceries = categoryID("Groceries", d)!
    let casino = categoryID("Casino", d)!, income = categoryID("Income", d)!
    func row(_ day: String, _ text: String, _ cents: Int, _ category: UUID?) -> Transaction {
        Transaction(accountID: account.id, date: Statement.date(day)!, text: text, cents: cents, categoryID: category)
    }
    var moved = row("06-11-2026", "TRF POUPANCA", -10_000, nil)
    moved.isTransfer = true
    d.transactions = [
        row("02-11-2026", "RESTAURANTE INVENTADO", -2_000, eating), row("03-11-2026", "RESTAURANTE INVENTADO", 500, eating),
        row("04-11-2026", "COMPRA PINGO DOCE PORTO", -3_000, groceries), row("05-11-2026", "ORDENADO INVENTADO", 100_000, income),
        row("07-11-2026", "BETCLIC", -5_000, casino), row("08-11-2026", "BETCLIC", 3_000, casino), moved,
        row("10-10-2026", "CAFE INVENTADO", -150, eating), row("10-11-2025", "CAFE INVENTADO", -900, eating),
        row("12-12-2026", "UBER EATS", -1_200, eating), row("13-12-2026", "UBER TRIP", -700, nil),
    ]
    let merchants = d.askMerchants()
    func read(_ text: String) -> AskReading { d.askReading(text, merchants: merchants, now: now) }
    let november = AskQuery.Period.month(year: 2026, month: 11)

    let english = read("how much on eating out in November?").query
    check("ask: the English example is read by rules", english == AskQuery(.spent, .label(eating), november))
    let portuguese = read("quanto gastei em bares este ano?").query
    check("ask: the Portuguese example is read by rules", portuguese == AskQuery(.spent, .label(eating), .year(2026)))
    check("ask: money back in a label reduces what was spent",
          english.map { d.askAnswer($0).value } == 1_500 && portuguese.map { d.askAnswer($0).value } == 2_850)

    let periods: [(String, AskQuery.Period)] = [
        ("spent this month", .month(year: 2026, month: 12)), ("gastei no mês passado", november),
        ("spent in December", .month(year: 2026, month: 12)), ("spent in January", .month(year: 2026, month: 1)),
        ("gastei em março de 2025", .month(year: 2025, month: 3)), ("spent in May", .month(year: 2026, month: 5)),
        ("spent this year", .year(2026)), ("gastei no ano passado", .year(2025)), ("spent in 2024", .year(2024)),
        ("quanto gastei desde sempre", .allTime), ("how much did I spend?", .allTime),
    ]
    check("ask: periods in both languages", periods.allSatisfy { read($0.0).query?.period == $0.1 })
    check("ask: a month later than now is last year's",
          d.askReading("spent in March", merchants: merchants, now: Statement.date("15-01-2026")!).query?.period == .month(year: 2025, month: 3))
    check("ask: comparisons",
          read("how much did I spend in November compared with October?").query == AskQuery(.spent, .all, november, .previous)
          && read("gastei mais do que no mês passado?").query == AskQuery(.spent, .all, .month(year: 2026, month: 12), .previous)
          && read("spent in November vs the same month last year").query == AskQuery(.spent, .all, november, .yearEarlier))
    check("ask: a count and a merchant",
          read("how many times did I pay uber eats?").query == AskQuery(.count, .merchant("UBER EATS"), .allTime)
          && read("quanto gastei no pingo doce?").query?.target == .merchant(d.transactions[2].text.merchantKey))
    check("ask: a short name two merchants share is not guessed",
          read("how much at uber?").merchants.count == 2 && read("how much at uber?").query == nil)
    check("ask: what a query cannot say is not answered by rules",
          ["how much did I spend last week?", "spent since March", "average spent on groceries", "spent more than 50",
           "spent on groceries and eating out", "quanto gastei em gelados?"].allSatisfy { read($0).query == nil })

    let targets: [AskQuery.Target] = [.all, .label(eating), .label(casino), .label(income), .merchant("BETCLIC")]
    let measures = AskQuery.Measure.allCases
    check("ask: every figure equals its rows", targets.allSatisfy { target in
        measures.allSatisfy { measure in
            [november, .year(2026), .allTime].allSatisfy { period in
                let a = d.askAnswer(AskQuery(measure, target, period))
                let sum = a.rows.reduce(0) { $0 + $1.cents }
                return a.value == (measure == .count ? a.rows.count : measure == .spent ? -sum : sum) && !a.rows.contains(where: \.isTransfer)
            }
        }
    })
    let sides = d.sides(Statement.date("15-11-2026")!)
    check("ask: a month's totals agree with Overview",
          d.askAnswer(AskQuery(.spent, .all, november)).value == sides.spent
          && d.askAnswer(AskQuery(.received, .all, november)).value == sides.income)
    check("ask: transfers are left out", !d.askRows(AskQuery(.spent, .all, .allTime)).contains { $0.id == moved.id })
    let compared = d.askAnswer(AskQuery(.spent, .all, november, .yearEarlier))
    check("ask: a comparison has its own figure", compared.other?.period == .month(year: 2025, month: 11) && compared.other?.value == 900)
    check("ask: the query is put in plain words",
          d.askWords(AskQuery(.spent, .label(eating), november, .previous), merchants: merchants)
          == "Spent, label Eating out, November 2026, compared with October 2026")

    modelChecks(d, merchants, now, check)
    panelChecks(d, now, check)
    undoChecks(in: dir, d, check)
}

@MainActor private func modelChecks(_ d: VaultData, _ merchants: [AskMerchant], _ now: Date, _ check: (String, Bool) -> Void) {
    let eating = categoryID("Eating out", d)!
    func read(_ text: String) -> AskReading { d.askReading(text, merchants: merchants, now: now) }
    let blown = read("how much did I blow on nights out in November?")
    let question = blown.modelQuestion(d)
    check("ask: an unknown word goes to the model", blown.query == nil && question != nil)
    check("ask: the answer of a sure model is taken",
          asked(question, InventedModel()) == AskQuery(.spent, .label(eating), .month(year: 2026, month: 11)))
    check("ask: what the rules read wins over the model",
          asked(question, InventedModel(["period": "this year", "measure": "count"]))?.period == .month(year: 2026, month: 11))
    check("ask: an unsure model gives no figure", asked(question, InventedModel(["sure": "no"])) == nil && !blown.closest(d).isEmpty)
    check("ask: an answer outside the choices is dropped",
          asked(question, InventedModel(["label": "Nights"])) == nil && asked(question, InventedModel(["period": "soon"])) == nil)
    check("ask: unknown words are never answered with everything", asked(question, InventedModel(["label": "none"])) == nil)

    let prompt = read("quanto torrei no uber?").modelQuestion(d)
    check("ask: the model is told only merchants the question names",
          prompt?.fields.first { $0.name == "merchant" }?.choices.count == 3
          && prompt.map { !($0.instructions + $0.prompt).uppercased().contains("BETCLIC") } == true)
    check("ask: the prompt holds no amounts or rows", question.map {
        !($0.instructions + $0.prompt).contains(where: \.isNumber) && !($0.instructions + $0.prompt).contains("INVENTADO")
            && $0.prompt == "Question: how much did I blow on nights out in November?"
    } == true)
    var off = d
    off.modelIsOff = true
    check("ask: switched off, the model is not asked and rules still answer",
          off.askReading("quanto torrei em gelados?", merchants: merchants, now: now).modelQuestion(off) == nil
          && off.askReading("how much on eating out in November?", merchants: merchants, now: now).query != nil)
}

@MainActor private func panelChecks(_ d: VaultData, _ now: Date, _ check: (String, Bool) -> Void) {
    let ask = AskModel(model: InventedModel(isAvailable: false))
    ask.open(d)
    let screens = [AskModel.Item(title: "Budgets", kind: "Screen", icon: "", pick: .screen("Budgets"))]
    let actions = [AskModel.Item(title: "Import statement", kind: "Action", icon: "", pick: .action(.importStatement))]
    func found(_ typed: String) -> [String] {
        ask.type(typed)
        return ask.items(d, screens: screens, actions: actions).map(\.title)
    }
    check("ask: screens, actions, labels and merchants are found while typing",
          found("budg") == ["Budgets"] && found("state") == ["Import statement"] && found("grocer") == ["Groceries"]
          && found("pingo") == ["Pingo Doce Porto"])

    ask.type("quanto torrei em gelados?")
    let none = ask.submit(d, now: now)
    var closest: [AskQuery] = []
    if case .filters(let q) = ask.shown { closest = q }
    check("ask: without a model, what is not understood gives the closest filters", none == nil && !closest.isEmpty)
    ask.type("how much on eating out in November?")
    check("ask: without a model, rules still answer", ask.submit(d, now: now) == nil && ask.shown != .find)

    ask.model = InventedModel()
    ask.type("how much did I blow on nights out?")
    let first = ask.submit(d, now: now)
    ask.type("how much did I blow on snacks?")
    let second = ask.submit(d, now: now)
    ask.receive(AskQuery(.spent, .all, .allTime), ticket: first?.ticket ?? -1, closest: [])
    check("ask: a late answer does not replace a newer question", second != nil && ask.shown == .thinking)
    ask.receive(nil, ticket: second?.ticket ?? -1, closest: closest)
    check("ask: no answer shows the closest filters", ask.shown == .filters(closest))
    ask.close()
    check("ask: closing forgets what was typed", ask.text.isEmpty && !ask.isOpen && ask.shown == .find && ask.merchants.isEmpty)
}

/// Command-Z also forgets the choice that was remembered for the model.
@MainActor private func undoChecks(in dir: URL, _ d: VaultData, _ check: (String, Bool) -> Void) {
    let service = TestRun.name("ask")
    defer { TestRun.removeSettings("ask") }
    let store = Store(bank: QuietBank(), defaults: UserDefaults(suiteName: service)!,
                      vault: Vault(url: dir.appendingPathComponent("ask.vault"), service: service))
    store.openDemo() // held in memory, nothing is written
    store.change { $0 = d }
    let row = d.transactions[0], label = categoryID("Leisure", d)!
    store.change { data in
        data.assign([row.id], to: label, always: false)
        data.rememberCorrection(for: [row], label: label)
    }
    let kept = store.data.labelCorrections.count
    store.undo()
    check("ask: undo also forgets a remembered label choice", kept == 1 && store.data.labelCorrections.isEmpty)
}

/// Stands in for the model on the device, which no check calls.
private struct InventedModel: LocalModel {
    var changed: [String: String]
    var isAvailable: Bool
    init(_ changed: [String: String] = [:], isAvailable: Bool = true) {
        self.changed = changed; self.isAvailable = isAvailable
    }
    func choose(instructions: String, prompt: String, fields: [ModelField]) async throws -> [String: String] {
        ["measure": "spent", "label": "Eating out", "merchant": "none", "period": "not said", "comparison": "none", "sure": "yes"]
            .merging(changed) { _, new in new }
    }
}

/// The checks do not wait, so this does.
private func asked(_ question: AskModelQuestion?, _ model: InventedModel) -> AskQuery? {
    final class Box: @unchecked Sendable { var query: AskQuery? }
    let box = Box(), done = DispatchSemaphore(value: 0)
    Task.detached {
        box.query = await question?.query(from: model)
        done.signal()
    }
    done.wait()
    return box.query
}
