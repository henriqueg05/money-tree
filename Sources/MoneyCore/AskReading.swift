import Foundation

// Reads a question, in English or Portuguese, by rules. What is read here is certain and wins over the
// model. The model is only asked what a question means when words are left that the rules do not know,
// and its answer is checked against the choices it was given.

enum AskText {
    static func words(_ text: String) -> [String] {
        text.folded.split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    static func set(_ text: String) -> Set<String> { Set(text.split(separator: " ").map(String.init)) }

    static let asking = set("HOW WHAT QUANTO QUANTA QUANTOS QUANTAS")
    static let spent = set("SPEND SPENT SPENDING PAID PAY COST GASTEI GASTO GASTOU GASTOS GASTAMOS GASTAR PAGUEI PAGO CUSTOU DESPESA DESPESAS")
    static let received = set("RECEIVE RECEIVED EARN EARNED INCOME GOT RECEBI RECEBIDO RECEBEU RECEBER GANHEI GANHO GANHOS ENTROU RENDIMENTO")
    static let counting = ["HOW MANY", "HOW OFTEN", "NUMBER OF", "QUANTAS VEZES", "NUMERO DE", "QUANTOS", "QUANTAS", "COUNT"]
    /// Words that say nothing about the query.
    static let filler = set("""
    HOW MUCH DID DO DOES I MY ME WE ON AT IN OF FOR THE A AN IS WAS WERE HAVE HAS HAD FROM TO WITH IT SO FAR TOTAL MONEY EUROS EURO \
    MANY TIMES WHAT WHATS S DURING THERE ALL GO WENT PAYMENTS QUANTO QUANTA QUE FOI E EU EM NO NA NOS NAS DE DO DA DOS DAS O OS AS \
    UM UMA COM PARA POR AO AOS PELO PELA DINHEIRO JA ATE AGORA FUI VEZES PAGAMENTOS
    """)
    /// Asked for something a query cannot say.
    static let unsupported = set("""
    YESTERDAY TODAY TOMORROW WEEK WEEKS WEEKEND DAY DAYS QUARTER MONTHS YEARS SINCE BETWEEN UNTIL EXCEPT WITHOUT BUT NOT AVERAGE \
    BALANCE BUDGET LEFT BIGGEST LARGEST MOST PER ONTEM HOJE AMANHA SEMANA SEMANAS DIA DIAS TRIMESTRE SEMESTRE MESES ANOS DESDE \
    ENTRE EXCEPTO EXCETO SEM NAO MEDIA SALDO ORCAMENTO MAIOR
    """)
    static let months: [String: Int] = {
        var out: [String: Int] = [:]
        for (i, name) in AskQuery.Period.names.enumerated() { out[name.folded] = i + 1 }
        let portuguese = "JANEIRO FEVEREIRO MARCO ABRIL MAIO JUNHO JULHO AGOSTO SETEMBRO OUTUBRO NOVEMBRO DEZEMBRO"
        for (i, name) in portuguese.split(separator: " ").enumerated() { out[String(name)] = i + 1 }
        return out
    }()
    /// Other words for the starting labels, by the label's folded name. The owner's own name comes first.
    static let otherNames: [(words: String, label: String)] = [
        ("COMPRAS DE SUPERMERCADO", "GROCERIES"), ("SUPERMERCADO", "GROCERIES"), ("SUPERMERCADOS", "GROCERIES"), ("MERCEARIA", "GROCERIES"),
        ("COMER FORA", "EATING OUT"), ("JANTAR FORA", "EATING OUT"), ("RESTAURANTES", "EATING OUT"), ("RESTAURANTE", "EATING OUT"),
        ("RESTAURANTS", "EATING OUT"), ("BARES", "EATING OUT"), ("BARS", "EATING OUT"), ("BAR", "EATING OUT"), ("CAFES", "EATING OUT"),
        ("CAFE", "EATING OUT"), ("TRANSPORTES", "TRANSPORT"), ("TRANSPORTE", "TRANSPORT"), ("CARRO", "CAR AND RIDES"), ("CAR", "CAR AND RIDES"),
        ("CASA", "HOME"), ("RENDA", "HOME"), ("RENT", "HOME"), ("CONTAS", "BILLS"), ("FATURAS", "BILLS"), ("SAUDE", "HEALTH"),
        ("EDUCACAO", "EDUCATION"), ("SUBSCRICOES", "SUBSCRIPTIONS"), ("ASSINATURAS", "SUBSCRIPTIONS"), ("COMPRAS", "SHOPPING"),
        ("LAZER", "LEISURE"), ("APOSTAS", "CASINO"), ("LEVANTAMENTOS", "CASH WITHDRAWALS"), ("COMISSOES", "BANK FEES"), ("OUTROS", "OTHER"),
    ]
    /// Never enough on their own to name a merchant.
    static let generic = set("RESTAURANTE CAFE FARMACIA BAR LOJA THE HOTEL CINEMA SUPER CLINICA PADARIA PASTELARIA")
}

public extension String {
    /// Whether what was typed asks something, rather than looks for something.
    var looksLikeQuestion: Bool {
        let words = AskText.words(self)
        if trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?") || words.contains(where: AskText.asking.contains) { return true }
        return words.count > 1 && words.contains { AskText.spent.contains($0) || AskText.received.contains($0) }
    }
}

/// What the rules made of a question.
public struct AskReading: Sendable {
    public let question: String
    public let measure: AskQuery.Measure?
    public let period: AskQuery.Period?
    public let comparison: AskQuery.Comparison?
    /// Labels named, by their own name or by another word for them.
    let labels: [(id: UUID, own: Bool)]
    /// Merchants the named words may stand for.
    public let merchants: [AskMerchant]
    /// Asked for something a query cannot say, or for two things at once.
    public let cannot: Bool
    /// Words the rules do not know.
    public let unknown: [String]
    let now: Date
    let calendar: Calendar

    /// The query, when the rules understood every word.
    public var query: AskQuery? {
        guard !cannot, unknown.isEmpty, merchants.count <= 1, labels.count <= 1,
              measure != nil || period != nil || !merchants.isEmpty || !labels.isEmpty else { return nil }
        let target: AskQuery.Target
        if let merchant = merchants.first {
            if labels.first?.own == true { return nil }
            target = .merchant(merchant.key)
        } else if let label = labels.first {
            target = .label(label.id)
        } else {
            target = .all
        }
        return finished(measure, target, period, comparison)
    }

    private func finished(_ measure: AskQuery.Measure?, _ target: AskQuery.Target, _ period: AskQuery.Period?,
                          _ comparison: AskQuery.Comparison?) -> AskQuery {
        let period = period ?? .allTime
        return AskQuery(measure ?? .spent, target, period, period == .allTime ? .nothing : comparison ?? .nothing)
    }

    /// The filters nearest to what was asked, at most four.
    public func closest(_ data: VaultData) -> [AskQuery] {
        let thisMonth = AskQuery.Period.month(of: now, calendar)
        let thisYear = AskQuery.Period.year(calendar.component(.year, from: now))
        let measure = measure ?? .spent, when = period ?? thisMonth
        var targets = merchants.prefix(3).map { AskQuery.Target.merchant($0.key) } + labels.prefix(3).map { .label($0.id) }
        // A label whose name begins like a word the rules did not know.
        for word in unknown where word.count >= 4 {
            for c in data.categories where AskText.words(c.name).contains(where: { $0.hasPrefix(word.prefix(4)) }) {
                targets.append(.label(c.id))
            }
        }
        var out: [AskQuery] = []
        func add(_ q: AskQuery) { if !out.contains(q), out.count < 4 { out.append(q) } }
        for target in targets { add(finished(measure, target, when, comparison)) }
        if period == nil { for target in targets { add(finished(measure, target, thisYear, nil)) } }
        add(finished(measure, .all, when, comparison))
        add(finished(measure == .received ? .spent : .received, .all, when, comparison))
        add(finished(measure, .all, thisYear, nil))
        add(finished(measure, .all, thisMonth.shifted(.previous), nil))
        return out
    }

    // MARK: The model

    private static let none = "none"
    private static let notSaid = "not said"
    private static let relative = ["this month", "last month", "this year", "last year", "all time"]
    private static let comparisons = ["none", "previous period", "year earlier"]

    /// Nil when there is nothing the model could settle. It is told the typed question and the label
    /// names, and may name only a merchant that the question names. No amounts or rows.
    public func modelQuestion(_ data: VaultData) -> AskModelQuestion? {
        guard !data.modelIsOff, !cannot, query == nil else { return nil }
        var labelIDs: [String: UUID] = [:]
        for c in data.categories where c.name != Self.none && labelIDs[c.name] == nil { labelIDs[c.name] = c.id }
        let labelNames = data.categories.map(\.name).filter { labelIDs[$0] != nil }
        var keys: [String: String] = [:]
        for m in merchants where m.name != Self.none && keys[m.name] == nil { keys[m.name] = m.key }
        let fields = [
            ModelField(name: "measure", choices: AskQuery.Measure.allCases.map(\.rawValue)),
            ModelField(name: "label", choices: labelNames + [Self.none]),
            ModelField(name: "merchant", choices: merchants.map(\.name).filter { keys[$0] != nil } + [Self.none]),
            ModelField(name: "period", choices: [Self.notSaid] + Self.relative + AskQuery.Period.names),
            ModelField(name: "comparison", choices: Self.comparisons),
            ModelField(name: "sure", choices: ["yes", "no"]),
        ]
        let instructions = """
        Turn a question about the owner's money, in English or Portuguese, into a query. Do not answer it and do not calculate.
        Labels: \(labelNames.joined(separator: ", "))
        Choose a label or a merchant only when the question means it, otherwise none.
        Answer sure "no" when the query cannot say what the question asks.
        """
        return AskModelQuestion(instructions: instructions, prompt: "Question: \(question)", fields: fields,
                                reading: self, labelIDs: labelIDs, merchantKeys: keys)
    }

    /// Nil when the model is not sure or answers outside its choices.
    fileprivate func query(from answer: [String: String], _ asked: AskModelQuestion) -> AskQuery? {
        guard asked.fields.allSatisfy({ f in answer[f.name].map(f.choices.contains) ?? false }), answer["sure"] == "yes",
              let modelMeasure = answer["measure"].flatMap(AskQuery.Measure.init(rawValue:)),
              let modelPeriod = answer["period"], let modelComparison = answer["comparison"],
              let labelName = answer["label"], let merchantName = answer["merchant"] else { return nil }
        let chosenLabel = asked.labelIDs[labelName], chosenMerchant = asked.merchantKeys[merchantName]
        let target: AskQuery.Target
        if merchants.count == 1 {
            if labels.contains(where: \.own) { return nil }
            target = .merchant(merchants[0].key)
        } else if merchants.count > 1 {
            guard let chosenMerchant else { return nil }
            target = .merchant(chosenMerchant)
        } else if let label = labels.first {
            target = .label(label.id)
        } else if let chosenLabel {
            target = .label(chosenLabel)
        } else if unknown.isEmpty {
            target = .all
        } else {
            // The unknown words named something, and nothing was found for them.
            return nil
        }
        let thisMonth = AskQuery.Period.month(of: now, calendar)
        let year = calendar.component(.year, from: now)
        let said: AskQuery.Period? = switch modelPeriod {
        case "this month": thisMonth
        case "last month": thisMonth.shifted(.previous)
        case "this year": .year(year)
        case "last year": .year(year - 1)
        case "all time", Self.notSaid: .allTime
        default: AskQuery.Period.names.firstIndex(of: modelPeriod).map { .latest(month: $0 + 1, now: now, calendar) }
        }
        let against: AskQuery.Comparison = switch modelComparison {
        case "previous period": .previous
        case "year earlier": .yearEarlier
        default: .nothing
        }
        return finished(measure ?? modelMeasure, target, period ?? said, comparison ?? against)
    }
}

/// What the model is told about one question.
public struct AskModelQuestion: Sendable {
    public let instructions: String
    public let prompt: String
    public let fields: [ModelField]
    let reading: AskReading
    let labelIDs: [String: UUID]
    let merchantKeys: [String: String]

    /// Nil when there is no model, when it fails, or when it is not sure.
    public func query(from model: any LocalModel) async -> AskQuery? {
        guard model.isAvailable,
              let answer = try? await model.choose(instructions: instructions, prompt: prompt, fields: fields) else { return nil }
        return reading.query(from: answer, self)
    }
}

// MARK: Reading

/// The words of a question, each taken once by what understands it.
private struct Words {
    let all: [String]
    var taken: [Bool]

    init(_ text: String) {
        all = AskText.words(text)
        taken = Array(repeating: false, count: all.count)
    }

    /// Where the words of `phrase` stand next to each other, none of them taken.
    func find(_ phrase: [String]) -> Int? {
        guard !phrase.isEmpty, phrase.count <= all.count else { return nil }
        return (0...(all.count - phrase.count)).first { i in
            phrase.indices.allSatisfy { !taken[i + $0] && all[i + $0] == phrase[$0] }
        }
    }

    mutating func take(at i: Int, _ count: Int) { for j in i..<(i + count) { taken[j] = true } }

    /// Takes every place the phrase stands. The first of them, or nil.
    @discardableResult
    mutating func take(_ phrase: String) -> Int? {
        let words = phrase.split(separator: " ").map(String.init)
        var first: Int?
        while let i = find(words) {
            first = min(first ?? i, i)
            take(at: i, words.count)
        }
        return first
    }

    var left: [String] { all.indices.filter { !taken[$0] }.map { all[$0] } }
}

public extension VaultData {
    func askReading(_ question: String, merchants: [AskMerchant], now: Date = .now, calendar: Calendar = .current) -> AskReading {
        var words = Words(question)
        let named = Self.takeMerchants(&words, merchants, categories)
        var cannot = named.two

        // What it is compared with.
        var comparison: AskQuery.Comparison?
        for phrase in ["SAME MONTH LAST YEAR", "SAME PERIOD LAST YEAR", "A YEAR EARLIER", "A YEAR BEFORE", "A YEAR AGO",
                       "MESMO MES DO ANO PASSADO", "MESMO PERIODO DO ANO PASSADO", "UM ANO ANTES", "HA UM ANO", "PERIODO HOMOLOGO"] {
            if words.take(phrase) != nil { comparison = .yearEarlier }
        }
        for phrase in ["THE MONTH BEFORE", "THE YEAR BEFORE", "THE PERIOD BEFORE", "PERIODO ANTERIOR"] {
            if words.take(phrase) != nil { comparison = .previous }
        }
        var marker: Int?
        for phrase in ["COMPARED", "COMPARE", "VS", "VERSUS", "THAN", "COMPARADO", "COMPARACAO", "COMPARAR", "DO QUE", "FACE A"] {
            if let i = words.take(phrase) { marker = min(marker ?? i, i) }
        }
        if marker != nil || comparison != nil {
            for phrase in ["MORE", "LESS", "MAIS", "MENOS"] { words.take(phrase) }
        }

        // When.
        let thisMonth = AskQuery.Period.month(of: now, calendar)
        let year = calendar.component(.year, from: now)
        var periods: [(at: Int, period: AskQuery.Period, last: Bool)] = []
        func found(_ i: Int, _ p: AskQuery.Period, last: Bool = false) {
            if !periods.contains(where: { $0.period == p }) { periods.append((i, p, last)) }
        }
        let phrases: [(String, AskQuery.Period, Bool)] = [
            ("THIS MONTH", thisMonth, false), ("ESTE MES", thisMonth, false), ("NESTE MES", thisMonth, false), ("DESTE MES", thisMonth, false),
            ("LAST MONTH", thisMonth.shifted(.previous)!, true), ("PREVIOUS MONTH", thisMonth.shifted(.previous)!, true),
            ("MES PASSADO", thisMonth.shifted(.previous)!, true), ("MES ANTERIOR", thisMonth.shifted(.previous)!, true),
            ("ULTIMO MES", thisMonth.shifted(.previous)!, true),
            ("THIS YEAR", .year(year), false), ("ESTE ANO", .year(year), false), ("NESTE ANO", .year(year), false), ("DESTE ANO", .year(year), false),
            ("LAST YEAR", .year(year - 1), true), ("PREVIOUS YEAR", .year(year - 1), true), ("ANO PASSADO", .year(year - 1), true),
            ("ANO ANTERIOR", .year(year - 1), true), ("ULTIMO ANO", .year(year - 1), true),
            ("ALL TIME", .allTime, false), ("DESDE SEMPRE", .allTime, false), ("DE SEMPRE", .allTime, false),
            ("EVER", .allTime, false), ("SEMPRE", .allTime, false),
        ]
        for (phrase, period, last) in phrases {
            if let i = words.take(phrase) { found(i, period, last: last) }
        }
        func yearAt(_ i: Int) -> Int? {
            guard words.all.indices.contains(i), !words.taken[i], words.all[i].count == 4, let n = Int(words.all[i]),
                  (2000...2099).contains(n) else { return nil }
            return n
        }
        for i in words.all.indices where !words.taken[i] {
            let word = words.all[i]
            guard let month = AskText.months[word] else { continue }
            var after = i + 1
            if words.all.indices.contains(after), ["DE", "OF"].contains(words.all[after]), yearAt(after + 1) != nil { after += 1 }
            let given = yearAt(after)
            // "May" is also an English verb.
            if word == "MAY", given == nil, i == 0 || !["IN", "OF", "FOR", "THAN", "VS", "AND", "WITH"].contains(words.all[i - 1]) { continue }
            words.take(at: i, 1)
            if let given {
                words.take(at: i + 1, after - i)
                found(i, .month(year: given, month: month))
            } else {
                found(i, .latest(month: month, now: now, calendar))
            }
        }
        for i in words.all.indices {
            if let n = yearAt(i) { words.take(at: i, 1); found(i, .year(n)) }
        }
        periods.sort { $0.at < $1.at }

        var period = periods.first?.period
        if periods.count == 1 {
            if let marker, comparison == nil {
                comparison = .previous
                // "More than last month" is about this one.
                if periods[0].last, marker < periods[0].at {
                    if case .year = periods[0].period { period = .year(year) } else { period = thisMonth }
                }
            }
        } else if periods.count == 2, marker != nil || comparison != nil {
            // The later one is asked about, the earlier one is what it is compared with.
            let both = periods.map(\.period)
            let main = Self.start(both[0], calendar) > Self.start(both[1], calendar) ? 0 : 1
            period = both[main]
            if both[main].shifted(.previous) == both[1 - main] { comparison = .previous }
            else if both[main].shifted(.yearEarlier) == both[1 - main] { comparison = .yearEarlier }
            else { cannot = true }
        } else if periods.count > 1 || (marker != nil && comparison == nil) {
            cannot = true
        }

        // What is measured.
        var counts = false
        for phrase in AskText.counting {
            if let i = words.take(phrase) {
                let next = i + phrase.split(separator: " ").count
                if !(words.all.indices.contains(next) && ["EURO", "EUROS"].contains(words.all[next])) { counts = true }
            }
        }
        var spent = false, received = false
        for phrase in ["CAME IN", "COME IN"] { if words.take(phrase) != nil { received = true } }
        for word in words.left {
            if AskText.spent.contains(word) { spent = true; words.take(word) }
            if AskText.received.contains(word) { received = true; words.take(word) }
        }
        if received, spent || counts { cannot = true }
        let measure: AskQuery.Measure? = counts ? .count : received ? .received : spent ? .spent : nil

        // Which label: the owner's names first, then other words for them.
        var labels: [(id: UUID, own: Bool)] = []
        for c in categories.sorted(by: { $0.name.count > $1.name.count }) {
            if words.take(AskText.words(c.name).joined(separator: " ")) != nil { labels.append((c.id, true)) }
        }
        for (other, label) in AskText.otherNames {
            guard let c = categories.first(where: { $0.name.folded == label }), words.take(other) != nil else { continue }
            if !labels.contains(where: { $0.id == c.id }) { labels.append((c.id, false)) }
        }
        if labels.count > 1 { cannot = true }

        let left = words.left
        if left.contains(where: { AskText.unsupported.contains($0) || $0.allSatisfy(\.isNumber) }) { cannot = true }
        return AskReading(question: question.trimmingCharacters(in: .whitespacesAndNewlines), measure: measure, period: period,
                          comparison: comparison, labels: labels, merchants: named.found, cannot: cannot,
                          unknown: left.filter { !AskText.filler.contains($0) }, now: now, calendar: calendar)
    }

    private static func start(_ p: AskQuery.Period, _ calendar: Calendar) -> Date {
        p.interval(calendar)?.start ?? .distantPast
    }

    /// Takes the words that name a merchant: its whole name, or the first words of it. `two` when the
    /// question names more than one.
    private static func takeMerchants(_ words: inout Words, _ merchants: [AskMerchant],
                                      _ categories: [Category]) -> (found: [AskMerchant], two: Bool) {
        var labelWords = Set(categories.map { AskText.words($0.name).joined(separator: " ") })
        labelWords.formUnion(AskText.otherNames.map(\.words))
        let all = words.all
        /// The longest run of words that names this merchant.
        func match(_ m: AskMerchant, _ words: Words) -> (at: Int, count: Int, whole: Bool)? {
            var best: (at: Int, count: Int, whole: Bool)?
            func consider(_ at: Int, _ count: Int, _ whole: Bool) {
                if best.map({ count > $0.count || (count == $0.count && whole && !$0.whole) }) ?? true { best = (at, count, whole) }
            }
            for name in [AskText.words(m.name), AskText.words(m.key)] where !name.isEmpty {
                if let at = words.find(name) {
                    // A name that is also a small word, such as NOS, needs a word before it that points to it.
                    let small = name.count == 1 && AskText.filler.contains(name[0])
                    if !small || (at > 0 && ["NA", "A", "AT", "COM", "WITH"].contains(all[at - 1])) { consider(at, name.count, true) }
                }
                for count in stride(from: name.count - 1, to: 0, by: -1) {
                    let part = Array(name.prefix(count))
                    if count == 1 {
                        let w = part[0]
                        if w.count < 3 || AskText.generic.contains(w) || AskText.filler.contains(w) || AskText.months[w] != nil
                            || AskText.spent.contains(w) || AskText.received.contains(w) || labelWords.contains(w) { continue }
                    }
                    if let at = words.find(part) { consider(at, count, false); break }
                }
            }
            return best
        }
        let matches = merchants.compactMap { m in match(m, words).map { (m, $0) } }
        guard let top = matches.max(by: { ($0.1.count, $0.1.whole ? 1 : 0) < ($1.1.count, $1.1.whole ? 1 : 0) })?.1
        else { return ([], false) }
        let same = matches.filter { $0.1.at == top.at && $0.1.count == top.count && $0.1.whole == top.whole }.map(\.0)
        words.take(at: top.at, top.count)
        let two = merchants.contains { match($0, words)?.whole == true }
        return (same, two)
    }
}
