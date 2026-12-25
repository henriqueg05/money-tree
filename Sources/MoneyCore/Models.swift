import Foundation

// Amounts are whole cents (Int), never Double, so totals cannot drift.

public enum AccountKind: String, Codable, CaseIterable, Identifiable {
    case current = "Current", savings = "Savings", cash = "Cash", card = "Credit card"
    public var id: String { rawValue }
}

public struct Account: Codable, Identifiable, Hashable {
    public var id = UUID()
    public var name: String
    public var kind: AccountKind
    public var openingCents: Int
    public init(name: String, kind: AccountKind, openingCents: Int = 0) {
        self.name = name; self.kind = kind; self.openingCents = openingCents
    }
}

/// e-Fatura sectors, used to compare spending with what the tax portal shows.
public enum TaxSector: String, Codable, CaseIterable, Identifiable {
    case general = "General family expenses", health = "Health", education = "Education"
    case housing = "Housing", restaurants = "Restaurants", transport = "Public transport"
    public var id: String { rawValue }
}

/// What the app does with a category, whatever the owner calls it.
public enum CategoryRole: String, Codable { case income, bills, home, subscriptions, people }

public struct Category: Codable, Identifiable, Hashable {
    public var id = UUID()
    public var name: String
    public var symbol: String
    public var budgetCents: Int?
    public var tax: TaxSector?
    public var role: CategoryRole?
    public init(_ name: String, _ symbol: String, tax: TaxSector? = nil, role: CategoryRole? = nil) {
        self.name = name; self.symbol = symbol; self.tax = tax; self.role = role
    }
}

public struct Transaction: Codable, Identifiable, Hashable {
    public var id = UUID()
    public var accountID: UUID
    public var date: Date
    public var text: String
    public var cents: Int
    public var categoryID: UUID?
    public var isTransfer = false
    public var note = ""
    /// Paid, but not booked by the bank yet. Optional, like anything added later, so that older files open.
    public var pending: Bool?
    /// The date, amount and text this row had while pending, so that the old statement adds nothing.
    public var wasPending: String?
    /// The bank row this row is linked to.
    public var bankRef: String?
    /// Added by the bank link, not by a file or by hand.
    public var fromBank: Bool?
    public var isPending: Bool { pending == true }
    public init(accountID: UUID, date: Date, text: String, cents: Int, categoryID: UUID? = nil, pending: Bool = false) {
        self.accountID = accountID; self.date = date; self.text = text
        self.cents = cents; self.categoryID = categoryID; self.pending = pending ? true : nil
    }
}

public struct Rule: Codable, Identifiable, Hashable {
    public var id = UUID()
    public var contains: String
    public var categoryID: UUID
    public init(contains: String, categoryID: UUID) { self.contains = contains; self.categoryID = categoryID }
}

public struct Goal: Codable, Identifiable, Hashable {
    public var id = UUID()
    public var name: String
    public var targetCents: Int
    public var savedCents: Int
    public var due: Date
    public init(name: String, targetCents: Int, savedCents: Int, due: Date) {
        self.name = name; self.targetCents = targetCents; self.savedCents = savedCents; self.due = due
    }
    /// What must be set aside each month from now to arrive on time.
    public func monthlyCents(from now: Date = .now) -> Int {
        let left = max(0, targetCents - savedCents)
        let months = max(1, Calendar.current.dateComponents([.month], from: now, to: due).month ?? 1)
        return Int((Double(left) / Double(months)).rounded(.up))
    }
}

public struct Holding: Codable, Identifiable, Hashable {
    public var id = UUID()
    public var name: String
    public var quantity: Double
    public var costCents: Int      // total paid
    public var valueCents: Int     // total value today
    public var updated: Date
    public init(name: String, quantity: Double, costCents: Int, valueCents: Int, updated: Date = .now) {
        self.name = name; self.quantity = quantity; self.costCents = costCents
        self.valueCents = valueCents; self.updated = updated
    }
}

/// An account at the bank, and the account here it goes into.
public struct BankLink: Codable, Equatable {
    public var key: String
    public var name: String
    /// Nil when the account is not imported.
    public var accountID: UUID?
    /// The bank's booked balance at the last update.
    public var bankCents: Int?
    public init(key: String, name: String, accountID: UUID? = nil, bankCents: Int? = nil) {
        self.key = key; self.name = name; self.accountID = accountID; self.bankCents = bankCents
    }
}

/// A bank row that may be one already here, waiting for the owner to say.
public struct BankQuestion: Codable, Equatable, Identifiable {
    public var id = UUID()
    /// The transaction already here.
    public var existing: UUID
    /// The bank row, not added yet.
    public var row: Transaction
    public init(existing: UUID, row: Transaction) { self.existing = existing; self.row = row }
}

public struct BankState: Codable, Equatable {
    public var links: [BankLink]
    public var lastUpdate: Date?
    public var consentEnds: Date?
    public var questions: [BankQuestion]
    public init(links: [BankLink] = [], lastUpdate: Date? = nil, consentEnds: Date? = nil, questions: [BankQuestion] = []) {
        self.links = links; self.lastUpdate = lastUpdate; self.consentEnds = consentEnds; self.questions = questions
    }
}

public struct VaultData: Codable {
    public var version = 1
    public var accounts: [Account] = []
    public var transactions: [Transaction] = []
    public var categories: [Category] = []
    public var rules: [Rule] = []
    public var goals: [Goal] = []
    public var holdings: [Holding] = []
    public var ignoredSubscriptions: [String] = []
    /// The bank link, once there is one. Optional, so that older files open.
    public var bank: BankState?
    /// When an encrypted copy was last saved. Optional, so that older files open.
    public var lastCopy: Date?
    /// What each feature keeps, under its own key. A new feature goes here, not in a new field.
    public var sections = Sections()
    /// Top-level keys from a later version, written back as they were.
    public private(set) var unknown: [String: JSONValue] = [:]
    public init() {}

    // Written out, so that unknown keys are kept. A field added above must be added to all three below.

    private enum Known: String, CodingKey, CaseIterable {
        case version, accounts, transactions, categories, rules, goals, holdings, ignoredSubscriptions, bank, lastCopy, sections
    }
    public static var knownKeys: Set<String> { Set(Known.allCases.map(\.rawValue)) }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Known.self)
        version = try c.decode(Int.self, forKey: .version)
        accounts = try c.decode([Account].self, forKey: .accounts)
        transactions = try c.decode([Transaction].self, forKey: .transactions)
        categories = try c.decode([Category].self, forKey: .categories)
        rules = try c.decode([Rule].self, forKey: .rules)
        goals = try c.decode([Goal].self, forKey: .goals)
        holdings = try c.decode([Holding].self, forKey: .holdings)
        ignoredSubscriptions = try c.decode([String].self, forKey: .ignoredSubscriptions)
        bank = try c.decodeIfPresent(BankState.self, forKey: .bank)
        lastCopy = try c.decodeIfPresent(Date.self, forKey: .lastCopy)
        sections = try c.decodeIfPresent(Sections.self, forKey: .sections) ?? Sections()
        let all = try decoder.container(keyedBy: AnyKey.self)
        for key in all.allKeys where Known(stringValue: key.stringValue) == nil {
            unknown[key.stringValue] = try all.decode(JSONValue.self, forKey: key)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var all = encoder.container(keyedBy: AnyKey.self)
        for (name, value) in unknown where Known(stringValue: name) == nil { try all.encode(value, forKey: AnyKey(name)) }
        var c = encoder.container(keyedBy: Known.self)
        try c.encode(version, forKey: .version)
        try c.encode(accounts, forKey: .accounts)
        try c.encode(transactions, forKey: .transactions)
        try c.encode(categories, forKey: .categories)
        try c.encode(rules, forKey: .rules)
        try c.encode(goals, forKey: .goals)
        try c.encode(holdings, forKey: .holdings)
        try c.encode(ignoredSubscriptions, forKey: .ignoredSubscriptions)
        try c.encodeIfPresent(bank, forKey: .bank)
        try c.encodeIfPresent(lastCopy, forKey: .lastCopy)
        if !sections.isEmpty { try c.encode(sections, forKey: .sections) }
    }

    /// There is data, and no copy of it from the last 30 days.
    public func copyIsDue(now: Date = .now) -> Bool {
        guard !accounts.isEmpty || !transactions.isEmpty else { return false }
        return lastCopy.map { now.timeIntervalSince($0) > 30 * 86_400 } ?? true
    }

    public static func starter() -> VaultData {
        var d = VaultData()
        d.version = 2
        let seed: [(Category, [String])] = [
            (Category("Groceries", "cart", tax: .general), ["CONTINENTE", "PINGO DOCE", "LIDL", "MERCADONA", "AUCHAN", "MINIPRECO", "ALDI", "INTERMARCHE"]),
            (Category("Eating out", "fork.knife", tax: .restaurants), ["UBER EATS", "GLOVO", "BOLT FOOD", "MCDONALD", "RESTAURANTE", "CAFE",
                "BAR", "CAFFE", "REST", "RESTAURANT", "PADARIA", "PASTELARIA", "CONFEITARIA", "QUIOSQUE", "BREAKFAST", "ADEGA", "TASCA",
                "CERVEJARIA", "VENDING", "BK", "BURGER", "KFC", "PIZZARIA", "SUSHI"]),
            (Category("Transport", "tram", tax: .transport), ["METRO DO PORTO", "ANDANTE", "STCP", "COMBOIOS", "FLIXBUS"]),
            (Category("Car and rides", "car", tax: .general), ["UBER", "BOLT", "GALP", "REPSOL", "VIA VERDE"]),
            (Category("Home", "house", tax: .housing, role: .home), ["RENDA"]),
            (Category("Bills", "bolt", tax: .general, role: .bills), ["EDP", "MEO", "VODAFONE", "NOS COMUNICACOES", "DIGI", "ALTICE", "MGAM QUOTAS"]),
            (Category("Health", "cross.case", tax: .health), ["FARMACIA", "CLINICA", "HOSPITAL"]),
            (Category("Education", "graduationcap", tax: .education), ["PROPINA", "UNIVERSIDADE", "PREPLY", "DUOLINGO", "UDEMY"]),
            (Category("Subscriptions", "repeat", tax: .general, role: .subscriptions), ["SPOTIFY", "NETFLIX", "APPLE.COM", "HBO", "DISNEY",
                "ANTHROPIC", "OPENAI", "GOOGLE", "MICROSOFT", "ADOBE", "YOUTUBE"]),
            (Category("Shopping", "bag", tax: .general), ["AMAZON", "WORTEN", "FNAC", "ZARA", "IKEA", "NIKE", "ADIDAS", "DECATHLON", "BERSHKA"]),
            (Category("Leisure", "ticket"), ["CINEMA", "STEAM"]),
            (Category("Casino", "dice"), ["BETCLIC", "BETANO", "SOLVERDE", "ESC ONLINE", "PLACARD", "BWIN", "LEBULL", "POKERSTARS", "CASINO", "SANTA CASA"]),
            (Category("People", "person.2", role: .people), []),
            (Category("Cash withdrawals", "banknote"), ["LEV.ATM", "LEV ATM", "LEVANTAMENTO"]),
            (Category("Bank fees", "building.columns"), ["I.SELO", "IMPOSTO SELO", "COM SERV", "COMISSAO", "ANUIDADE", "DISPONIB. CARTAO"]),
            (Category("Income", "arrow.down.circle", role: .income), ["ORDENADO", "VENCIMENTO", "BOLSA", "CRED.DIV", "DIVIDENDO"]),
            (Category("Other", "square.grid.2x2"), []),
        ]
        for (c, words) in seed {
            d.categories.append(c)
            d.rules += words.map { Rule(contains: $0, categoryID: c.id) }
        }
        return d
    }

    // MARK: Totals

    /// Every row, pending ones included.
    public func balance(_ a: Account) -> Int {
        transactions.reduce(a.openingCents) { $1.accountID == a.id ? $0 + $1.cents : $0 }
    }
    /// What the bank shows: pending rows left out.
    public func bookedBalance(_ a: Account) -> Int {
        transactions.reduce(a.openingCents) { $1.accountID == a.id && !$1.isPending ? $0 + $1.cents : $0 }
    }
    public var cashCents: Int { accounts.reduce(0) { $0 + balance($1) } }
    public var investedCents: Int { holdings.reduce(0) { $0 + $1.valueCents } }
    public var netWorthCents: Int { cashCents + investedCents }

    public func inMonth(_ month: Date) -> [Transaction] {
        guard let r = Calendar.current.dateInterval(of: .month, for: month) else { return [] }
        return transactions.filter { $0.date >= r.start && $0.date < r.end && !$0.isTransfer }
    }
    public func income(_ month: Date) -> Int { sides(month).income }
    public func spent(_ month: Date) -> Int { sides(month).spent }
    /// Spending per category. Refunds in the same category reduce it.
    public func spentByCategory(_ month: Date) -> [UUID?: Int] {
        var out: [UUID?: Int] = [:]
        let incomeID = categories.first { $0.role == .income }?.id
        for t in inMonth(month) where t.cents < 0 || (t.categoryID != nil && t.categoryID != incomeID) {
            out[t.categoryID, default: 0] -= t.cents
        }
        return out.filter { $0.value > 0 }
    }

    // MARK: Rules and transfers

    /// A rule for exactly this merchant wins. Otherwise the longest rule found at the start of a word,
    /// so "UBER EATS" beats "UBER". A transfer to someone that no rule knows goes to People.
    public func category(for text: String) -> UUID? { Matcher(self).category(for: text) }

    /// Money out of one account and into another within 3 days is a transfer, not spending.
    mutating func pairTransfers(_ fresh: Set<UUID>) {
        for i in transactions.indices where fresh.contains(transactions[i].id) && !transactions[i].isTransfer && !transactions[i].isPending {
            let a = transactions[i]
            if let j = transactions.indices.first(where: {
                let b = transactions[$0]
                return !b.isTransfer && !b.isPending && b.accountID != a.accountID && a.cents != 0 && b.cents == -a.cents
                    && abs(b.date.timeIntervalSince(a.date)) <= 3 * 86_400
            }) {
                transactions[i].isTransfer = true
                transactions[j].isTransfer = true
            }
        }
    }
}

// MARK: Editing categories and rules

public extension VaultData {
    /// Sets the picked rows. With `always`, later rows from the same merchant get this category too,
    /// as do its rows that have none. A category already on another row is left alone.
    mutating func assign(_ ids: Set<UUID>, to category: UUID?, always: Bool) {
        let keys = Set(transactions.filter { ids.contains($0.id) }.map(\.text.merchantKey))
        for i in transactions.indices {
            let t = transactions[i]
            if ids.contains(t.id) || (always && t.categoryID == nil && !t.isTransfer && keys.contains(t.text.merchantKey)) {
                transactions[i].categoryID = category
            }
        }
        guard always, let category else { return }
        for k in keys.sorted() where !k.isEmpty {
            rules.removeAll { $0.contains == k }
            rules.append(Rule(contains: k, categoryID: category))
        }
    }

    /// The transactions stay, without a category.
    mutating func deleteCategory(_ id: UUID) {
        for i in transactions.indices where transactions[i].categoryID == id { transactions[i].categoryID = nil }
        rules.removeAll { $0.categoryID == id }
        categories.removeAll { $0.id == id }
    }

    private func isFree(_ name: String, except id: UUID? = nil) -> Bool {
        !name.folded.isEmpty && !categories.contains { $0.id != id && $0.name.folded == name.folded }
    }

    /// Nil when the name is empty or taken.
    @discardableResult
    mutating func addCategory(name: String, symbol: String, tax: TaxSector?) -> UUID? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isFree(name) else { return nil }
        let c = Category(name, symbol, tax: tax)
        categories.append(c)
        return c.id
    }

    @discardableResult
    mutating func updateCategory(_ id: UUID, name: String, symbol: String, tax: TaxSector?) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isFree(name, except: id), let i = categories.firstIndex(where: { $0.id == id }) else { return false }
        if countsAsOneResult(id) { setCountsAsOneResult(true, for: id) }
        categories[i].name = name; categories[i].symbol = symbol; categories[i].tax = tax
        return true
    }

    @discardableResult
    mutating func addRule(_ contains: String, categoryID: UUID) -> Bool {
        let words = contains.trimmingCharacters(in: .whitespacesAndNewlines).hidingLongNumbers.folded
        guard !words.isEmpty, categories.contains(where: { $0.id == categoryID }) else { return false }
        rules.removeAll { $0.contains.folded == words }
        rules.append(Rule(contains: words, categoryID: categoryID))
        return true
    }

    mutating func removeRule(_ id: UUID) { rules.removeAll { $0.id == id } }
}

/// The rules, prepared once so that a whole statement can be labelled quickly.
struct Matcher {
    private var exact: [String: UUID] = [:]
    private var plain: [(words: [Character], category: UUID)] = []
    private let people: UUID?

    init(_ d: VaultData) {
        people = d.categories.first { $0.role == .people }?.id
        for r in d.rules {
            let words = r.contains.folded
            guard !words.isEmpty else { continue }
            exact[r.contains.merchantKey] = r.categoryID // the latest one wins
            plain.append((Array(words), r.categoryID))
        }
        // Longest first; among equals, the earlier rule.
        plain = plain.enumerated()
            .sorted { ($1.element.words.count, $0.offset) < ($0.element.words.count, $1.offset) }
            .map(\.element)
    }

    /// `key` is the text's merchant key when the caller has it already.
    func category(for text: String, key: String? = nil) -> UUID? {
        if let c = exact[key ?? text.merchantKey] { return c }
        let folded = text.folded, t = Array(folded)
        if let r = plain.first(where: { Self.found($0.words, in: t) }) { return r.category }
        return ["TR-IPS", "TRF", "TRANSF", "MB WAY", "MBWAY", "P2P"].contains(where: folded.hasPrefix) ? people : nil
    }

    /// At the start of a word. A rule of four characters or fewer must end one too: BAR, not BARBEARIA.
    static func found(_ rule: [Character], in text: [Character]) -> Bool {
        func inWord(_ c: Character) -> Bool { c.isLetter || c.isNumber }
        guard rule.count <= text.count else { return false }
        for i in 0...(text.count - rule.count) {
            let end = i + rule.count
            guard text[i] == rule.first, text[i..<end].elementsEqual(rule) else { continue }
            if i > 0, inWord(rule[0]), inWord(text[i - 1]) { continue }
            if rule.count <= 4, end < text.count, inWord(rule[rule.count - 1]), inWord(text[end]) { continue }
            return true
        }
        return false
    }
}

public extension String {
    /// Upper case, no accents, single spaces.
    var folded: String {
        folding(options: [.diacriticInsensitive], locale: Locale(identifier: "pt_PT")).uppercased()
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    /// The stable part of a merchant line: no digits, dates or card numbers.
    var merchantKey: String {
        let noise: Set<String> = ["COMPRA", "COMPRAS", "PAG", "PAGAMENTO", "DD", "DEBITO", "DIRETO", "CARTAO", "MB", "WAY", "TRF", "DE", "DO", "DA", "CONTACTLESS", "TR", "IPS", "TRANSF"]
        let words = folded.split { !($0.isLetter || $0 == ".") }.map(String.init).filter { $0.count > 1 && !noise.contains($0) }
        return words.isEmpty ? folded : words.prefix(3).joined(separator: " ")
    }
}

public enum Money {
    private static let f: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .currency; f.currencyCode = "EUR"; f.locale = Locale(identifier: "pt_PT")
        f.usesGroupingSeparator = true
        return f
    }()
    public static func format(_ cents: Int, sign: Bool = false) -> String {
        let s = f.string(from: NSDecimalNumber(value: cents).dividing(by: 100)) ?? "\(cents)"
        return sign && cents > 0 ? "+" + s : s
    }
    /// Accepts 1.234,56 and 1,234.56 and -12,5 and 12 €.
    public static func parse(_ raw: String) -> Int? {
        var s = raw.uppercased().replacingOccurrences(of: "EUR", with: "").replacingOccurrences(of: "€", with: "")
            .replacingOccurrences(of: "\u{2212}", with: "-")
        s.removeAll { $0.isWhitespace }
        var negative = false
        if s.hasPrefix("-") || s.hasSuffix("-") { negative = true; s = s.trimmingCharacters(in: .init(charactersIn: "-")) }
        if s.hasPrefix("+") { s.removeFirst() }
        guard !s.isEmpty, s.allSatisfy({ "0123456789.,".contains($0) }), s.contains(where: \.isNumber) else { return nil }
        var whole = s, frac = ""
        if let i = s.lastIndex(where: { $0 == "," || $0 == "." }) {
            let tail = String(s[s.index(after: i)...])
            if tail.count <= 2 { whole = String(s[..<i]); frac = tail }
        }
        whole.removeAll { $0 == "," || $0 == "." }
        guard whole.count <= 12, let w = Int(whole.isEmpty ? "0" : whole),
              let c = Int((frac + "00").prefix(2)) else { return nil }
        return (w * 100 + c) * (negative ? -1 : 1)
    }
}
