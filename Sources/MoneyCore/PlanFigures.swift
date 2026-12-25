import Foundation

// Income, category kinds, usual spending and this month, read from the rows. Nothing here is stored.

public struct PlanIncomeAmount: Identifiable, Equatable, Sendable {
    public enum Basis: Equatable, Sendable {
        case typed
        /// The lowest of this many complete months.
        case lowestOf(months: Int)
    }
    public var id: UUID { income.id }
    public let income: PlanIncome
    /// What counts in a month: nothing after the end month.
    public let cents: Int
    public let basis: Basis
    /// Holiday and Christmas pay over a year, never part of monthly money.
    public let extraYearCents: Int
}

/// Money coming in again and again, for the owner to confirm as income.
public struct PlanProposal: Identifiable, Equatable, Sendable {
    public var id: String { key }
    public let key: String
    public let name: String
    public let cents: Int
    public let day: Int
}

public struct PlanUsualLine: Equatable, Sendable {
    /// Nil is spending without a label.
    public let categoryID: UUID?
    /// Nil for spending without a label.
    public let kind: PlanKind?
    public let cents: Int
}

public struct PlanCostLine: Equatable, Sendable {
    public let costID: UUID
    public let categoryID: UUID?
    public let importance: RegularCost.Importance
    /// What to set aside this month, my part only.
    public let cents: Int
}

public struct PlanUsual: Equatable, Sendable {
    /// Complete months the medians come from, oldest first, 0 to 3.
    public let months: [PlanMonth]
    /// The date of the newest imported row. Nil without one.
    public let newestRow: Date?
    public var monthsUsed: Int { months.count }
    public let lines: [PlanUsualLine]
    public let costLines: [PlanCostLine]

    private func total(_ kind: PlanKind) -> Int { lines.reduce(0) { $0 + ($1.kind == kind ? $1.cents : 0) } }
    private func costs(_ importance: RegularCost.Importance) -> Int {
        costLines.reduce(0) { $0 + ($1.importance == importance ? $1.cents : 0) }
    }
    public var essentialCents: Int { total(.essential) + costs(.essential) }
    public var optionalCents: Int { total(.optional) + costs(.optional) }
    public var savingCents: Int { total(.saving) }
    public var unlabelledCents: Int { lines.reduce(0) { $0 + ($1.categoryID == nil ? $1.cents : 0) } }
    /// What a month of living costs: essential, optional and unlabelled.
    public var livingCents: Int { essentialCents + optionalCents + unlabelledCents }
}

public struct PlanMonthFigures: Equatable, Sendable {
    public let planned: PlanParts
    /// Unlabelled spending counts as optional.
    public let real: PlanParts
    /// My part of monthly costs due this month and not paid yet. Not free money.
    public let reservedCents: Int
    public let leftCents: Int
    public let nextIncome: Date
    public let daysToIncome: Int
    public let perDayCents: Int
}

public extension VaultData {
    // MARK: Income

    /// The last three months before this one that the imports cover in full, newest first. See `Coverage`.
    internal func planCompleteMonths(now: Date, calendar: Calendar) -> [PlanMonth] {
        let coverage = Coverage(self, calendar: calendar)
        guard let first = coverage.first else { return [] }
        var month = PlanMonth(index: PlanMonth(now, calendar: calendar).index - 1)
        var out: [PlanMonth] = []
        while out.count < 3, month.start(calendar) >= first {
            if coverage.covers(month.start(calendar), now: now) { out.append(month) }
            month = PlanMonth(index: month.index - 1)
        }
        return out
    }

    private var planMoneyIn: [Transaction] { transactions.filter { $0.cents > 0 && !$0.isTransfer && !$0.isPending } }

    func planIncomes(now: Date = .now, calendar: Calendar = .current) -> [PlanIncomeAmount] {
        let current = PlanMonth(now, calendar: calendar)
        let complete = planCompleteMonths(now: now, calendar: calendar)
        return (planSettings.incomes ?? []).map { income in
            var cents = income.cents, basis = PlanIncomeAmount.Basis.typed
            if income.kind == .irregular, let words = income.matchText?.folded, !words.isEmpty, !complete.isEmpty {
                let rows = planMoneyIn.filter { $0.text.folded.contains(words) && PlanMonth($0.date, calendar: calendar) < current }
                if !rows.isEmpty {
                    cents = complete.map { m in rows.reduce(0) { $0 + (PlanMonth($1.date, calendar: calendar) == m ? $1.cents : 0) } }.min()!
                    basis = .lowestOf(months: complete.count)
                }
            }
            let over = income.end.map { $0 < current } ?? false
            let extra = income.kind == .salary && income.extraPays == true && !over ? income.cents * 2 : 0
            return PlanIncomeAmount(income: income, cents: over ? 0 : cents, basis: basis, extraYearCents: extra)
        }
    }

    /// Same merchant, a similar amount in at least two of the last three complete months. Nothing is added by itself.
    func planProposals(now: Date = .now, calendar: Calendar = .current) -> [PlanProposal] {
        let complete = Set(planCompleteMonths(now: now, calendar: calendar))
        let incomes = planSettings.incomes ?? []
        let rows = planMoneyIn.filter { complete.contains(PlanMonth($0.date, calendar: calendar)) }
        return Dictionary(grouping: rows) { $0.text.merchantKey }.compactMap { key, list -> PlanProposal? in
            let taken = incomes.contains { i in
                if i.name.merchantKey == key { return true }
                guard let words = i.matchText?.folded, !words.isEmpty else { return false }
                return list.contains { $0.text.folded.contains(words) }
            }
            guard !taken else { return nil }
            for last in list.sorted(by: { $0.date > $1.date }) {
                let same = list.filter { abs($0.cents - last.cents) * 100 <= last.cents * 15 }
                guard Set(same.map { PlanMonth($0.date, calendar: calendar) }).count >= 2 else { continue }
                let days = same.map { calendar.component(.day, from: $0.date) }.sorted()
                return PlanProposal(key: key, name: key.capitalized, cents: last.cents, day: days[days.count / 2])
            }
            return nil
        }.sorted { ($1.cents, $0.key) < ($0.cents, $1.key) }
    }

    // MARK: Category kinds

    /// Nil for the income category, which is not spending.
    func planKind(of category: UUID) -> PlanKind? {
        planKinds()[category]
    }

    internal func planKinds() -> [UUID: PlanKind] {
        let chosen = planSettings.kinds ?? [:]
        var out: [UUID: PlanKind] = [:]
        for c in categories where c.role != .income {
            let essential = c.role == .home || c.role == .bills
                || [TaxSector.health, .education, .transport, .housing].contains(where: { $0 == c.tax })
                || c.symbol == "cart" || c.symbol == "building.columns" || c.name.folded == "BANK FEES"
            out[c.id] = chosen[c.id.uuidString].flatMap(PlanKind.init) ?? (essential ? .essential : .optional)
        }
        return out
    }

    // MARK: Spending

    /// Spending of one month per category, nil being unlabelled. Refunds in a category reduce it.
    private func planSpending(_ month: PlanMonth, leavingOut: Set<UUID>, calendar: Calendar) -> [UUID?: Int] {
        let income = Set(categories.filter { $0.role == .income }.map(\.id))
        let known = Set(categories.map(\.id))
        var out: [UUID?: Int] = [:]
        for t in transactions where !t.isTransfer && !leavingOut.contains(t.id) && PlanMonth(t.date, calendar: calendar) == month {
            let category = t.categoryID.flatMap { known.contains($0) ? $0 : nil }
            if let category { if income.contains(category) { continue } } else if t.cents >= 0 { continue }
            out[category, default: 0] -= t.cents
        }
        return out.filter { $0.value > 0 }
    }

    func planUsual(now: Date = .now, calendar: Calendar = .current) -> PlanUsual {
        let book = costBook(now: now, calendar: calendar, pending: true)
        let months = planCompleteMonths(now: now, calendar: calendar)
        let leftOut = book.matchedIDs.union(cancelledCharges(now: now))
        let spending = months.map { planSpending($0, leavingOut: leftOut, calendar: calendar) }
        let kinds = planKinds()
        let ids: [UUID?] = categories.filter { $0.role != .income }.map(\.id) + [nil]
        let lines = ids.compactMap { id -> PlanUsualLine? in
            let values = spending.map { $0[id] ?? 0 }.sorted()
            guard !values.isEmpty else { return nil }
            let n = values.count
            let median = n % 2 == 1 ? values[n / 2] : (values[n / 2 - 1] + values[n / 2] + 1) / 2
            guard median > 0 else { return nil }
            return PlanUsualLine(categoryID: id, kind: id.flatMap { kinds[$0] }, cents: median)
        }
        let costLines = book.costs.compactMap { c -> PlanCostLine? in
            let cents = c.paidBy == .family ? 0 : book.setAside(c, in: now)
            return cents > 0 ? PlanCostLine(costID: c.id, categoryID: c.categoryID, importance: c.importance, cents: cents) : nil
        }
        return PlanUsual(months: months.reversed(), newestRow: Coverage(self, calendar: calendar).newest,
                         lines: lines, costLines: costLines)
    }

    // MARK: This month

    /// The next day money comes in after today, else the first of next month.
    func planNextIncome(now: Date = .now, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now), current = PlanMonth(now, calendar: calendar)
        let next = PlanMonth(index: current.index + 1)
        let dates = (planSettings.incomes ?? []).flatMap { income in
            [current, next].compactMap { m -> Date? in
                if let end = income.end, end < m { return nil }
                let date = m.day(income.day, calendar)
                return date > today ? date : nil
            }
        }
        return dates.min() ?? next.start(calendar)
    }

    /// A cost paid less often than monthly counts as what is set aside each month, plus whatever
    /// a payment took beyond that, so that the month it is paid does not look overspent.
    func planMonthFigures(planned: PlanParts, now: Date = .now, calendar: Calendar = .current) -> PlanMonthFigures {
        let book = costBook(now: now, calendar: calendar, pending: true)
        let current = PlanMonth(now, calendar: calendar)
        let kinds = planKinds()
        var real = PlanParts(essential: 0, optional: 0, saving: 0)
        func add(_ cents: Int, _ kind: PlanKind) {
            switch kind {
            case .essential: real.essential += cents
            case .optional: real.optional += cents
            case .saving: real.saving += cents
            }
        }
        for (id, cents) in planSpending(current, leavingOut: book.matchedIDs, calendar: calendar) {
            add(cents, id.flatMap { kinds[$0] } ?? .optional)
        }
        for c in book.costs where c.paidBy != .family {
            let paid = book.matches.reduce(0) {
                $0 + ($1.costID == c.id && PlanMonth($1.date, calendar: calendar) == current ? $1.spendingCents : 0)
            }
            let aside = c.interval > 1 ? book.setAside(c, in: now) : 0
            add(paid + aside, c.importance == .essential ? .essential : .optional)
        }
        // Costs paid less often are already in `real` as their set-aside.
        let monthly = Set(book.costs.filter { $0.interval == 1 && $0.paidBy != .family }.map(\.id))
        let reserved = book.due(from: current.start(calendar), to: current.day(31, calendar))
            .reduce(0) { $0 + (monthly.contains($1.costID) ? $1.myCents : 0) }
        let left = max(0, planned.essential + planned.optional - real.essential - real.optional - reserved)
        let next = planNextIncome(now: now, calendar: calendar)
        let days = max(1, calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: next).day ?? 1)
        return PlanMonthFigures(planned: planned, real: real, reservedCents: reserved, leftCents: left, nextIncome: next,
                                daysToIncome: days, perDayCents: left / days)
    }
}
