import Foundation

// The published rules the plan follows, each with its words, its source and its arithmetic.
// Sources marked checked were read on 25 December 2026, and each links to the page that was read.
// The others are Money Tree's own rules, a book, or arithmetic.

public struct PlanSource: Hashable, Sendable {
    public let title: String
    public let link: String?
    public let checked: Bool
}

public struct PlanRule: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let formula: String
    public let source: PlanSource
}

/// The three parts of the income after essentials are taken into account.
public struct PlanFit: Equatable, Sendable {
    public let incomeCents: Int
    /// The plain split of the income, before fitting.
    public let plain: PlanParts
    public let fitted: PlanParts
    public let essentialNeedCents: Int
    /// What essentials take beyond the whole income.
    public let gapCents: Int
    public let message: String?
}

public struct PlanParts: Equatable, Sendable {
    public var essential: Int
    public var optional: Int
    public var saving: Int
    public init(essential: Int, optional: Int, saving: Int) {
        self.essential = essential; self.optional = optional; self.saving = saving
    }
    public var total: Int { essential + optional + saving }
}

public struct PlanProjection: Equatable, Sendable {
    public let years: Int
    public let percent: Int
    public let paidInCents: Int
    public let cents: Int
    /// In today's money, with prices rising 2 percent a year.
    public let todayCents: Int
}

public enum PlanRules {
    public static let defaultSplit = PlanSplit(essential: 50, optional: 30, saving: 20)
    public static let saveTenSplit = PlanSplit(essential: 50, optional: 40, saving: 10)
    public static let fundMonthsRange = 4...6
    public static let debtPercent = 35
    public static let soonYears = 5
    public static let inflationPercent = 2
    public static let projectionYears = [5, 10, 20]
    public static let projectionPercents = [0, 3, 6]
    /// The largest amount taken, 10 thousand million euros, so that sums and percentages cannot overflow.
    public static let maxCents = 1_000_000_000_000

    private static func own(_ title: String, _ link: String? = nil) -> PlanSource {
        PlanSource(title: title, link: link, checked: false)
    }

    private static func read(_ title: String, _ link: String) -> PlanSource {
        PlanSource(title: title, link: link, checked: true)
    }

    public static let split = PlanRule(
        id: "split", name: "50, 30, 20",
        formula: "Income is 50 percent essentials, 30 percent optional spending and 20 percent saving.",
        source: own("Elizabeth Warren and Amelia Warren Tyagi, All Your Worth, 2005"))
    public static let saveTen = PlanRule(
        id: "saveTen", name: "Save 10 percent",
        formula: "Income is 50 percent essentials, 40 percent optional spending and 10 percent saving.",
        source: read("Caixa Geral de Depósitos, Saldo Positivo", "https://www.cgd.pt/Site/Saldo-Positivo/guias-e-infografias/Documents/Infografia_mandamentos-contra-a-crise.pdf"))
    public static let fit = PlanRule(
        id: "fit", name: "Fit to your essentials",
        formula: "Essentials are what you usually spend on them. Above their share, the difference comes from optional spending, then saving. Below it, the rest goes to saving.",
        source: own("Money Tree's own rule"))
    public static let fund = PlanRule(
        id: "fund", name: "Emergency fund",
        formula: "Months times what you usually spend in a month, essential and optional.",
        source: read("At least 4 to 6 months of all monthly spending, fixed and variable: Banco de Portugal advice as quoted by Notícias ao Minuto", "https://www.noticiasaominuto.com/economia/3002169/quer-ter-carteira-a-prova-de-imprevistos-as-dicas-do-banco-de-portugal"))
    public static let order = PlanRule(
        id: "order", name: "Order of saving",
        formula: "Saving goes to high-interest debt, then the emergency fund up to \(fundMonthsRange.lowerBound) months, or your target if smaller. Then half of what is left goes to the fund until its target, and the rest to goals by date, then investing.",
        source: read("Emergency fund and expensive debts before investing: Doutor Finanças", "https://www.doutorfinancas.pt/investimentos/o-que-o-investidor-deve-saber-antes-de-comecar-a-investir/"))
    public static let debt = PlanRule(
        id: "debt", name: "Loan payments",
        formula: "Monthly loan payments above 35 percent of income are high.",
        source: read("DECO PROteste", "https://www.deco.proteste.pt/investe/depositos-certificados/pagamentos/artigos/2025/10/dez-dicas-financeiras-para-gerir-bem-o-dinheiro"))
    public static let soon = PlanRule(
        id: "soon", name: "Money needed soon",
        formula: "Money needed within 5 years is not money for investing.",
        source: own("Money Tree's own cautious rule"))
    public static let limits = PlanRule(
        id: "limits", name: "Category limits",
        formula: "Each optional category gets what you usually spend in it, scaled down in proportion when together they are above the optional share.",
        source: own("Money Tree's own rule"))
    public static let whatIf = PlanRule(
        id: "whatIf", name: "What if",
        formula: "Each month the balance grows by a twelfth of the yearly rate, then the amount is added. Today's money divides by 2 percent a year of rising prices. No return is promised.",
        source: own("Compound interest arithmetic"))

    public static let all = [split, saveTen, fit, fund, order, debt, soon, limits, whatIf]

    // MARK: Arithmetic

    /// Whole cents in proportion to the weights, by largest remainder, adding exactly to the total.
    public static func parts(of total: Int, weights: [Int]) -> [Int] {
        let weights = weights.map { max(0, $0) }
        let sum = weights.reduce(0, +)
        guard total > 0, sum > 0 else { return weights.map { _ in 0 } }
        let exact = weights.map { w -> (quotient: Int, remainder: Int) in
            let r = sum.dividingFullWidth(total.multipliedFullWidth(by: w))
            return (r.quotient, r.remainder)
        }
        var out = exact.map(\.quotient)
        let left = total - out.reduce(0, +)
        for i in weights.indices.sorted(by: { (exact[$1].remainder, $0) < (exact[$0].remainder, $1) }).prefix(left) { out[i] += 1 }
        return out
    }

    /// `hasEssentials` is false when nothing says what essentials cost: the plain split is kept.
    /// `complete` is false without a complete month of spending: what is known can then raise essentials,
    /// but an unused part of their share is not moved to saving.
    public static func fit(income: Int, split: PlanSplit, essential need: Int, hasEssentials: Bool,
                           complete: Bool = true) -> PlanFit {
        let income = max(0, income), need = max(0, need)
        let p = parts(of: income, weights: [split.essential, split.optional, split.saving])
        let plain = PlanParts(essential: p[0], optional: p[1], saving: p[2])
        var fitted = plain, gap = 0, message: String?
        if hasEssentials, need > plain.essential {
            var more = need - plain.essential
            let fromOptional = min(more, fitted.optional)
            fitted.optional -= fromOptional; more -= fromOptional
            let fromSaving = min(more, fitted.saving)
            fitted.saving -= fromSaving; more -= fromSaving
            fitted.essential = need - more
            gap = more
            message = gap > 0
                ? "Essentials are above your income. Nothing is left for optional spending or saving, and there is nothing to invest."
                : "Essentials are above their share. The difference comes out of optional spending first, then saving."
        } else if hasEssentials, complete {
            fitted.saving += plain.essential - need
            fitted.essential = need
        }
        return PlanFit(incomeCents: income, plain: plain, fitted: fitted, essentialNeedCents: need, gapCents: gap, message: message)
    }

    /// Target, and months covered in tenths, rounded down. No months without a usual spending.
    public static func fund(monthly: Int, months: Int, saved: Int) -> (target: Int, coveredTenths: Int?) {
        (monthly * months, monthly > 0 ? max(0, saved) * 10 / monthly : nil)
    }

    /// What a goal needs this month. Due this month or earlier is late, and needs all that is missing.
    public static func goalMonthly(missing: Int, monthsLeft: Int) -> (cents: Int, late: Bool) {
        let missing = max(0, missing)
        guard monthsLeft > 0 else { return (missing, missing > 0) }
        return (missing / monthsLeft + (missing % monthsLeft > 0 ? 1 : 0), false)
    }

    public static func debtIsHigh(payments: Int, income: Int) -> Bool { payments * 100 > max(0, income) * debtPercent }

    /// Deposits at each month's end, compounded monthly.
    public static func project(monthly: Int, years: Int, percent: Int) -> PlanProjection {
        let monthly = min(max(0, monthly), maxCents)
        func rounded(_ value: Decimal, _ places: Int) -> Decimal {
            var value = value, out = Decimal()
            NSDecimalRound(&out, &value, places, .plain)
            return out
        }
        // Through text, as NSDecimalNumber's integer values are wrong for long numbers.
        func whole(_ value: Decimal) -> Int { Int("\(rounded(value, 0))") ?? .max }
        let growth = 1 + rounded(Decimal(percent) / 1200, 16), deposit = Decimal(monthly)
        var balance = Decimal(0)
        for _ in 0..<max(0, years * 12) { balance = rounded(balance * growth + deposit, 12) }
        var prices = Decimal(1)
        for _ in 0..<max(0, years) { prices = rounded(prices * Decimal(100 + inflationPercent) / 100, 16) }
        return PlanProjection(years: years, percent: percent, paidInCents: monthly * max(0, years * 12),
                              cents: whole(balance), todayCents: whole(rounded(balance / prices, 6)))
    }

    /// Every horizon at every rate, shortest and lowest first.
    public static func whatIf(monthly: Int) -> [PlanProjection] {
        projectionYears.flatMap { years in projectionPercents.map { project(monthly: monthly, years: years, percent: $0) } }
    }
}
