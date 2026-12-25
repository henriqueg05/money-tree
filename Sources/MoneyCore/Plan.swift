import Foundation

// The monthly plan: what the owner has typed and chosen, kept in its own section. Everything
// worked out from it is in the other Plan files and is never stored.

private let planSection = "plan"

/// A calendar month.
public struct PlanMonth: Codable, Hashable, Comparable, Sendable {
    public var year: Int
    public var month: Int
    public init(year: Int, month: Int) { self.year = year; self.month = month }
    public init(_ date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month], from: date)
        year = c.year!; month = c.month!
    }
    var index: Int { year * 12 + month - 1 }
    init(index: Int) { year = index / 12; month = index % 12 + 1 }
    public static func < (a: Self, b: Self) -> Bool { a.index < b.index }

    func start(_ calendar: Calendar) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: 1))! }
    /// The day in this month, or its last day when it has fewer.
    func day(_ day: Int, _ calendar: Calendar) -> Date {
        let first = start(calendar)
        let length = calendar.range(of: .day, in: .month, for: first)!.count
        return calendar.date(byAdding: .day, value: min(max(1, day), length) - 1, to: first)!
    }
}

public struct PlanIncome: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable, CaseIterable { case allowance, salary, grant, irregular }

    public var id: UUID
    public var name: String
    /// Stored as text, so that a value from a later version does not make the section unreadable.
    public var kindName: String
    /// What reaches the account each time.
    public var cents: Int
    public var day: Int
    /// Counts up to and including this month.
    public var end: PlanMonth?
    /// A salary paid 14 times a year: holiday and Christmas pay.
    public var extraPays: Bool?
    /// For irregular income: words that find its rows.
    public var matchText: String?

    public init(id: UUID = UUID(), name: String, kind: Kind, cents: Int, day: Int, end: PlanMonth? = nil,
                extraPays: Bool = false, matchText: String? = nil) {
        self.id = id; self.name = name; kindName = kind.rawValue; self.cents = cents; self.day = day
        self.end = end; self.extraPays = extraPays ? true : nil; self.matchText = matchText
    }

    public var kind: Kind { Kind(rawValue: kindName) ?? .allowance }
}

/// Which part of the plan a category's spending belongs to.
public enum PlanKind: String, Sendable, CaseIterable { case essential, optional, saving }

/// Percentages of the income. They add to 100.
public struct PlanSplit: Codable, Hashable, Sendable {
    public var essential: Int
    public var optional: Int
    public var saving: Int
    public init(essential: Int, optional: Int, saving: Int) {
        self.essential = essential; self.optional = optional; self.saving = saving
    }
    public var isValid: Bool {
        [essential, optional, saving].allSatisfy { (0...100).contains($0) } && essential + optional + saving == 100
    }
}

public enum PlanSplitChoice: String, Sendable, CaseIterable { case fiftyThirtyTwenty, saveTen, custom }

public struct PlanDebt: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var owedCents: Int
    public var monthlyCents: Int
    public var highInterest: Bool
    public init(id: UUID = UUID(), name: String, owedCents: Int, monthlyCents: Int, highInterest: Bool) {
        self.id = id; self.name = name; self.owedCents = owedCents
        self.monthlyCents = monthlyCents; self.highInterest = highInterest
    }
}

/// The section as stored. Every field is optional, so that any earlier shape still opens.
public struct PlanSettings: Codable, Equatable, Sendable {
    public var incomes: [PlanIncome]?
    /// Category kinds the owner changed, by category id.
    public var kinds: [String: String]?
    public var splitName: String?
    public var custom: PlanSplit?
    public var fundMonths: Int?
    public var fundAccountID: UUID?
    public var fundGoalID: UUID?
    public var debts: [PlanDebt]?
    /// The monthly amount to invest that the owner set himself, and why.
    public var investCents: Int?
    public var investReason: String?
    /// Money he needs within 5 years, beyond his goals.
    public var neededSoonCents: Int?

    public init() {}

    public var splitChoice: PlanSplitChoice { splitName.flatMap(PlanSplitChoice.init) ?? .fiftyThirtyTwenty }
    public var split: PlanSplit {
        switch splitChoice {
        case .saveTen: PlanRules.saveTenSplit
        case .custom: custom.flatMap { $0.isValid ? $0 : nil } ?? PlanRules.defaultSplit
        case .fiftyThirtyTwenty: PlanRules.defaultSplit
        }
    }
}

public extension VaultData {
    var planSettings: PlanSettings { (try? sections.value(PlanSettings.self, for: planSection)) ?? PlanSettings() }

    /// False, and nothing changes, when the stored section cannot be read.
    private mutating func changePlan(_ change: (inout PlanSettings) -> Void) -> Bool {
        do {
            var stored = try sections.value(PlanSettings.self, for: planSection) ?? PlanSettings()
            change(&stored)
            try sections.set(stored, for: planSection)
            return true
        } catch {
            return false
        }
    }

    /// Adds the income, or replaces the one with its id. False without a name, or with a day or amount that cannot be.
    @discardableResult
    mutating func savePlanIncome(_ income: PlanIncome) -> Bool {
        var income = income
        income.name = income.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !income.name.isEmpty, (0...PlanRules.maxCents).contains(income.cents),
              (1...31).contains(income.day) else { return false }
        return changePlan { s in
            var list = s.incomes ?? []
            if let i = list.firstIndex(where: { $0.id == income.id }) { list[i] = income } else { list.append(income) }
            s.incomes = list
        }
    }

    @discardableResult
    mutating func removePlanIncome(_ id: UUID) -> Bool { changePlan { $0.incomes?.removeAll { $0.id == id } } }

    /// Nil goes back to the default.
    @discardableResult
    mutating func setPlanKind(_ kind: PlanKind?, for category: UUID) -> Bool {
        changePlan { s in
            var kinds = s.kinds ?? [:]
            kinds[category.uuidString] = kind?.rawValue
            s.kinds = kinds
        }
    }

    /// False, and nothing changes, for custom percentages that do not add to 100.
    @discardableResult
    mutating func setPlanSplit(_ choice: PlanSplitChoice, custom: PlanSplit? = nil) -> Bool {
        if choice == .custom, (custom ?? planSettings.custom)?.isValid != true { return false }
        return changePlan { s in
            s.splitName = choice.rawValue
            if choice == .custom, let custom { s.custom = custom }
        }
    }

    @discardableResult
    mutating func setPlanFundMonths(_ months: Int) -> Bool {
        guard (1...6).contains(months) else { return false }
        return changePlan { $0.fundMonths = months }
    }

    /// The fund is one account or one goal, or neither yet.
    @discardableResult
    mutating func setPlanFund(account: UUID) -> Bool { changePlan { $0.fundAccountID = account; $0.fundGoalID = nil } }
    @discardableResult
    mutating func setPlanFund(goal: UUID) -> Bool { changePlan { $0.fundGoalID = goal; $0.fundAccountID = nil } }
    @discardableResult
    mutating func clearPlanFund() -> Bool { changePlan { $0.fundGoalID = nil; $0.fundAccountID = nil } }

    @discardableResult
    mutating func savePlanDebt(_ debt: PlanDebt) -> Bool {
        var debt = debt
        debt.name = debt.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let range = 0...PlanRules.maxCents
        guard !debt.name.isEmpty, range.contains(debt.owedCents), range.contains(debt.monthlyCents) else { return false }
        return changePlan { s in
            var list = s.debts ?? []
            if let i = list.firstIndex(where: { $0.id == debt.id }) { list[i] = debt } else { list.append(debt) }
            s.debts = list
        }
    }

    @discardableResult
    mutating func removePlanDebt(_ id: UUID) -> Bool { changePlan { $0.debts?.removeAll { $0.id == id } } }

    /// Nil goes back to what the rule gives.
    @discardableResult
    mutating func setPlanInvest(_ cents: Int?, reason: String = "") -> Bool {
        if let cents, !(0...PlanRules.maxCents).contains(cents) { return false }
        return changePlan { $0.investCents = cents; $0.investReason = cents == nil ? nil : reason }
    }

    @discardableResult
    mutating func setPlanNeededSoon(_ cents: Int) -> Bool {
        guard (0...PlanRules.maxCents).contains(cents) else { return false }
        return changePlan { $0.neededSoonCents = cents }
    }
}
