import Foundation

// The whole plan for one moment: what the screen shows.

public struct PlanFund: Equatable, Sendable {
    public let months: Int
    /// Fewer than 4 months, which he may choose when the family pays some cost.
    public let ownChoice: Bool
    /// What he may choose from.
    public let allowed: ClosedRange<Int>
    public let monthlyCents: Int
    public let targetCents: Int
    public let savedCents: Int
    public let coveredTenths: Int?
    /// At this month's pace. Nil when nothing goes to it, or without a usual spending.
    public let fullDate: Date?
    /// Enough to start investing. False without a usual spending.
    public let ready: Bool
    /// What is missing before investing. 0 when ready, or when it cannot be known yet.
    public let shortCents: Int
}

public struct PlanDebtShare: Equatable, Sendable {
    public let debtID: UUID
    public let cents: Int
}

public struct PlanGoalShare: Equatable, Sendable {
    public let goalID: UUID
    public let neededCents: Int
    public let cents: Int
    public let late: Bool
}

/// Where the saving share goes. The amounts add exactly to it.
public struct PlanOrder: Equatable, Sendable {
    public let savingCents: Int
    public let debts: [PlanDebtShare]
    public let fundCents: Int
    public let goals: [PlanGoalShare]
    public let investCents: Int
    public let unallocatedCents: Int
    /// The invest amount is the one he set.
    public let investIsOwn: Bool
    public let investReason: String?
    /// High-interest debt still open: with the fund's shortfall, why the rule invests nothing.
    public let openDebtCents: Int
}

public struct PlanLimit: Identifiable, Equatable, Sendable {
    public var id: UUID { categoryID }
    public let categoryID: UUID
    public let usualCents: Int
    public let limitCents: Int
    /// The budget the category has now.
    public let budgetCents: Int?
}

public struct PlanSummary: Equatable, Sendable {
    public let incomes: [PlanIncomeAmount]
    public let incomeCents: Int
    public let extraYearCents: Int
    public let usual: PlanUsual
    public let fit: PlanFit
    public let fund: PlanFund
    public let order: PlanOrder
    public let loanCents: Int
    public let debtIsHigh: Bool
    /// Goals dated within 5 years, the fund's aside, plus what he typed. Not money for investing.
    public let neededSoonCents: Int
    public let limits: [PlanLimit]
    public let month: PlanMonthFigures
}

public extension VaultData {
    func plan(now: Date = .now, calendar: Calendar = .current) -> PlanSummary {
        let settings = planSettings
        let incomes = planIncomes(now: now, calendar: calendar)
        let income = incomes.reduce(0) { $0 + $1.cents }
        let usual = planUsual(now: now, calendar: calendar)
        let counted = regularCosts.filter { !$0.isEnded(now: now, calendar: calendar) }
        let hasEssentials = usual.essentialCents > 0 || counted.contains { $0.myCents > 0 }
        let fit = PlanRules.fit(income: income, split: settings.split, essential: usual.essentialCents,
                                hasEssentials: hasEssentials, complete: usual.monthsUsed > 0)

        let allowed = familyCovers(now: now, calendar: calendar) > 0 ? 1...6 : PlanRules.fundMonthsRange
        let months = min(max(settings.fundMonths ?? 6, allowed.lowerBound), allowed.upperBound)
        let fundGoal = goals.first { $0.id == settings.fundGoalID }
        let held = fundGoal?.savedCents ?? accounts.first { $0.id == settings.fundAccountID }.map(balance) ?? 0
        let saved = min(max(0, held), PlanRules.maxCents)
        // A cost counts here spread evenly: this month's set-aside can be a whole year at once.
        let aside = usual.costLines.reduce(0) { $0 + $1.cents }
        let even = counted.reduce(0) { $0 + $1.myMonthlyCents }
        let monthly = min(usual.livingCents - aside + even, PlanRules.maxCents)
        let size = PlanRules.fund(monthly: monthly, months: months, saved: saved)
        // Without a complete month of spending, what a month costs is not known well enough to invest.
        let known = usual.monthsUsed > 0 && monthly > 0
        let threshold = known ? monthly * min(months, PlanRules.fundMonthsRange.lowerBound) : 0
        let ready = known && saved >= threshold

        // The order of the saving share. An amount he set to invest is taken out first.
        let saving = fit.fitted.saving
        let own = settings.investCents.map { min(max(0, $0), saving) }
        var left = saving - (own ?? 0)
        func take(_ wanted: Int) -> Int {
            let cents = min(left, max(0, wanted))
            left -= cents
            return cents
        }
        let high = (settings.debts ?? []).filter { $0.highInterest && $0.owedCents > 0 }
        let openDebt = high.reduce(0) { $0 + $1.owedCents }
        let debtShares = high.map { PlanDebtShare(debtID: $0.id, cents: take($0.owedCents)) }
        // The fund comes whole first only up to 4 months, or his smaller target. Above that it takes half of
        // what is left, the odd cent with it. Without a known month's cost, all of it comes first.
        let forFund = left
        let firstShare = take((known ? threshold : size.target) - saved)
        let halfShare = known ? take(min(left / 2 + left % 2, size.target - saved - firstShare)) : 0
        let fundShare = firstShare + halfShare
        let current = PlanMonth(now, calendar: calendar)
        let others = goals.filter { $0.id != settings.fundGoalID }.sorted { ($0.due, $0.name) < ($1.due, $1.name) }
        let goalShares = others.compactMap { g -> PlanGoalShare? in
            let missing = g.targetCents - g.savedCents
            guard missing > 0 else { return nil }
            let need = PlanRules.goalMonthly(missing: missing, monthsLeft: PlanMonth(g.due, calendar: calendar).index - current.index)
            return PlanGoalShare(goalID: g.id, neededCents: need.cents, cents: take(need.cents), late: need.late)
        }
        let invest = own ?? (openDebt == 0 && ready ? take(left) : 0)
        let order = PlanOrder(savingCents: saving, debts: debtShares, fundCents: fundShare, goals: goalShares,
                              investCents: invest, unallocatedCents: left, investIsOwn: own != nil,
                              investReason: own == nil ? nil : settings.investReason, openDebtCents: openDebt)

        let missing = max(0, size.target - saved)
        var fullDate: Date?
        if size.target > 0, missing == 0 {
            fullDate = now
        } else if fundShare > 0 {
            // At this month's pace: all of it up to the first part, then half.
            let first = max(0, (known ? threshold : size.target) - saved)
            let half = forFund / 2 + forFund % 2
            var count = first / forFund
            var over = missing - count * forFund
            if count * forFund < first {
                // The month that crosses the first part.
                let rest = first - count * forFund, above = forFund - rest
                over -= rest + (above / 2 + above % 2)
                count += 1
            }
            if over > 0 { count += (over + half - 1) / half }
            fullDate = calendar.date(byAdding: .month, value: count, to: now)
        }
        let fund = PlanFund(months: months, ownChoice: months < PlanRules.fundMonthsRange.lowerBound, allowed: allowed,
                            monthlyCents: monthly, targetCents: size.target, savedCents: saved,
                            coveredTenths: size.coveredTenths, fullDate: fullDate, ready: ready,
                            shortCents: max(0, threshold - saved))

        let loans = (settings.debts ?? []).reduce(0) { $0 + ($1.owedCents > 0 ? $1.monthlyCents : 0) }
        let horizon = calendar.date(byAdding: .year, value: PlanRules.soonYears, to: now) ?? now
        let soon = others.reduce(settings.neededSoonCents ?? 0) { $0 + ($1.due <= horizon ? min($1.targetCents, PlanRules.maxCents) : 0) }

        return PlanSummary(incomes: incomes, incomeCents: income,
                           extraYearCents: incomes.reduce(0) { $0 + $1.extraYearCents },
                           usual: usual, fit: fit, fund: fund, order: order, loanCents: loans,
                           debtIsHigh: PlanRules.debtIsHigh(payments: loans, income: income), neededSoonCents: soon,
                           limits: planLimits(usual: usual, share: fit.fitted.optional),
                           month: planMonthFigures(planned: fit.fitted, now: now, calendar: calendar))
    }

    /// A limit for each optional category with usual spending, its optional costs included.
    func planLimits(usual: PlanUsual, share: Int) -> [PlanLimit] {
        let kinds = planKinds()
        let wanted = categories.filter { kinds[$0.id] == .optional }.compactMap { c -> (Category, Int)? in
            let rows = usual.lines.first { $0.categoryID == c.id }?.cents ?? 0
            let costs = usual.costLines.reduce(0) { $0 + ($1.categoryID == c.id && $1.importance == .optional ? $1.cents : 0) }
            return rows + costs > 0 ? (c, rows + costs) : nil
        }
        let total = wanted.reduce(0) { $0 + $1.1 }
        let limits = total > share ? PlanRules.parts(of: share, weights: wanted.map(\.1)) : wanted.map(\.1)
        return zip(wanted, limits).map { pair, limit in
            PlanLimit(categoryID: pair.0.id, usualCents: pair.1, limitCents: limit, budgetCents: pair.0.budgetCents)
        }
    }

    /// Sets the limits as budgets, in one change. A limit of nothing leaves the budget as it is.
    /// False when nothing changed.
    @discardableResult
    mutating func usePlanBudgets(now: Date = .now, calendar: Calendar = .current) -> Bool {
        var changed = false
        for l in plan(now: now, calendar: calendar).limits where l.limitCents > 0 && l.limitCents != l.budgetCents {
            guard let i = categories.firstIndex(where: { $0.id == l.categoryID }) else { continue }
            categories[i].budgetCents = l.limitCents
            changed = true
        }
        return changed
    }
}
