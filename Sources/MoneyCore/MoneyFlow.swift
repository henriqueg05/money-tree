import Foundation

// Where a month's or a year's money came from and where it went, by category. The rules are those of
// `sides`: transfers are left out, and a one-result category counts by its net of each month.

/// One category's money on one side. A nil category is the rows without one.
public struct FlowAmount: Equatable {
    public let category: UUID?
    public let cents: Int
    public init(category: UUID?, cents: Int) { self.category = category; self.cents = cents }
}

public struct MoneyFlow: Equatable {
    /// Money in by category, largest first.
    public let sources: [FlowAmount]
    /// Money out by category, largest first.
    public let uses: [FlowAmount]

    public init(sources: [UUID?: Int], uses: [UUID?: Int]) {
        self.sources = Self.ordered(sources)
        self.uses = Self.ordered(uses)
    }

    public var income: Int { sources.reduce(0) { $0 + $1.cents } }
    public var spent: Int { uses.reduce(0) { $0 + $1.cents } }
    public var kept: Int { max(0, income - spent) }
    /// What was spent beyond the money that came in.
    public var fromSavings: Int { max(0, spent - income) }
    /// What each side of the drawing adds up to.
    public var total: Int { max(income, spent) }

    private static func ordered(_ amounts: [UUID?: Int]) -> [FlowAmount] {
        amounts.filter { $0.value > 0 }
            .map { FlowAmount(category: $0.key, cents: $0.value) }
            .sorted { $0.cents != $1.cents ? $0.cents > $1.cents : ($0.category?.uuidString ?? "") < ($1.category?.uuidString ?? "") }
    }

    /// The largest amounts of an ordered list, and the ones too many to draw on their own.
    public static func banded(_ list: [FlowAmount], most: Int = 7) -> (shown: [FlowAmount], smaller: [FlowAmount]) {
        (Array(list.prefix(most)), Array(list.dropFirst(most)))
    }

    /// The flows added together, category by category.
    public static func sum(_ flows: [MoneyFlow]) -> MoneyFlow {
        var sources: [UUID?: Int] = [:], uses: [UUID?: Int] = [:]
        for flow in flows {
            for a in flow.sources { sources[a.category, default: 0] += a.cents }
            for a in flow.uses { uses[a.category, default: 0] += a.cents }
        }
        return MoneyFlow(sources: sources, uses: uses)
    }
}

/// One month of a year.
public struct FlowMonth: Equatable {
    /// The start of the month.
    public let month: Date
    public let flow: MoneyFlow
    /// Whether it has any row that is not a transfer.
    public let hasRows: Bool
    /// Negative when more went out than came in.
    public var net: Int { flow.income - flow.spent }
}

public extension VaultData {
    func moneyFlow(month: Date) -> MoneyFlow {
        let nets = oneResults(month)
        var sources: [UUID?: Int] = [:], uses: [UUID?: Int] = [:]
        for t in inMonth(month) where t.categoryID.map({ nets[$0] == nil }) ?? true {
            if t.cents > 0 { sources[t.categoryID, default: 0] += t.cents } else { uses[t.categoryID, default: 0] -= t.cents }
        }
        for (id, net) in nets {
            if net > 0 { sources[id, default: 0] += net } else { uses[id, default: 0] -= net }
        }
        return MoneyFlow(sources: sources, uses: uses)
    }

    /// The twelve months of the calendar year that `date` is in, January first.
    func flowMonths(yearOf date: Date) -> [FlowMonth] {
        let calendar = Calendar.current
        guard let start = calendar.dateInterval(of: .year, for: date)?.start else { return [] }
        return (0..<12).compactMap { n in
            calendar.date(byAdding: .month, value: n, to: start).map {
                FlowMonth(month: $0, flow: moneyFlow(month: $0), hasRows: !inMonth($0).isEmpty)
            }
        }
    }
}
