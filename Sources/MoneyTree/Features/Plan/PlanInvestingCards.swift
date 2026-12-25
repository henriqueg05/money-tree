import Charts
import MoneyCore
import MoneyUI
import SwiftUI

/// The broad kinds of investing in plain words, and what a monthly amount could grow to.
struct PlanInvestingCard: View {
    @EnvironmentObject var store: Store
    let plan: PlanSummary
    @State private var typed: Int?

    private static let kinds: [(name: String, text: String)] = [
        ("Deposits and savings certificates",
         "The amount put in is rarely lost. Interest can stay below rising prices. For money needed soon; some lock it for a first period."),
        ("Bond funds",
         "Can lose value when interest rates rise or a borrower does not pay. For money that can stay at least 3 years."),
        ("Wide share funds",
         "Can fall by half and take years to recover. For money that can stay at least 5 years, better 10 or more."),
        ("Single shares",
         "One company can lose everything. Only for money you could lose entirely and leave for many years."),
        ("Crypto",
         "Can lose everything, with little protection. Only for money you could lose entirely. Waiting longer does not make it safe."),
    ]

    var body: some View {
        Card(title: "Kinds of investing") {
            ForEach(Self.kinds, id: \.name) { kind in
                VStack(alignment: .leading, spacing: 4) {
                    Text(kind.name).font(.body.weight(.medium))
                    Text(kind.text).quiet().fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("General explanations by Money Tree, not checked against CMVM.").quiet().fixedSize(horizontal: false, vertical: true)
        }
        whatIf
    }

    private var whatIf: some View {
        let monthly = min(typed ?? plan.order.investCents, PlanRules.maxCents)
        return Card(title: "What if") {
            Text("An assumption, not a forecast. No return is promised.").quiet()
            HStack(spacing: 12) {
                Text("Another monthly amount (€)").accessibilityHidden(true)
                MoneyField(title: "Another monthly amount (€)", cents: $typed).labelsHidden().frame(width: 140)
                Text("Showing \(store.money(monthly)) a month.").monospacedDigit()
            }
            if monthly > 0 {
                let all = PlanRules.whatIf(monthly: monthly)
                chart(all)
                table(all)
            } else {
                Text("Type a monthly amount to see what it could become.").quiet()
            }
        }
    }

    private func chart(_ all: [PlanProjection]) -> some View {
        Chart(Array(all.indices), id: \.self) { i in
            let p = all[i]
            BarMark(x: .value("Years", "\(p.years) years"), y: .value("Euros", Double(p.cents) / 100))
                .foregroundStyle(by: .value("Rate", "\(p.percent) percent"))
                .position(by: .value("Rate", "\(p.percent) percent"))
        }
        .chartForegroundStyleScale(["0 percent": Theme.leaf.opacity(0.35), "3 percent": Theme.leaf.opacity(0.65),
                                    "6 percent": Theme.leaf])
        .chartXAxis { AxisMarks { _ in AxisValueLabel().foregroundStyle(Theme.soft) } }
        .chartYAxis {
            if !store.amountsHidden { AxisMarks { _ in AxisGridLine(); AxisValueLabel().foregroundStyle(Theme.soft) } }
        }
        .accessibilityHidden(true)
        .frame(height: 180)
    }

    private func table(_ all: [PlanProjection]) -> some View {
        Grid(alignment: .trailing, horizontalSpacing: 26, verticalSpacing: 8) {
            GridRow {
                Text("After").gridColumnAlignment(.leading)
                Text("Put in")
                ForEach(PlanRules.projectionPercents, id: \.self) { Text("At \($0) percent") }
            }
            .quiet()
            ForEach(PlanRules.projectionYears, id: \.self) { years in
                let row = all.filter { $0.years == years }
                GridRow(alignment: .top) {
                    Text("\(years) years")
                    Amount(row.first?.paidInCents ?? 0)
                    ForEach(row, id: \.percent) { p in
                        VStack(alignment: .trailing, spacing: 2) {
                            Amount(p.cents)
                            Text("today's money \(store.money(p.todayCents))").quiet()
                        }
                    }
                }
                .monospacedDigit()
            }
        }
    }
}

/// Every rule with its words, the owner's numbers in it and where it comes from.
struct PlanRulesCard: View {
    @EnvironmentObject var store: Store
    let plan: PlanSummary

    var body: some View {
        Card(title: "How this is worked out") {
            Text("These are general rules applied to your numbers, not advice from a licensed adviser.").quiet()
            ForEach(PlanRules.all) { rule in
                VStack(alignment: .leading, spacing: 4) {
                    Text(rule.name).font(.body.weight(.medium))
                    Text(rule.formula).fixedSize(horizontal: false, vertical: true)
                    Text(numbers(rule)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Text("Source: \(rule.source.title)\(rule.source.checked || ["not yet checked", "own rule", "own cautious rule", "arithmetic"].contains(where: { rule.source.title.contains($0) }) ? "" : ". Not yet checked").")
                            .quiet().fixedSize(horizontal: false, vertical: true)
                        if let link = rule.source.link, let url = URL(string: link) {
                            Link(url.host() ?? link, destination: url)
                        }
                    }
                }
                if rule.id != PlanRules.all.last?.id { Divider() }
            }
        }
    }

    private func numbers(_ rule: PlanRule) -> String {
        let money = { store.money($0) }
        let income = plan.incomeCents, order = plan.order, fit = plan.fit
        func parts(_ split: PlanSplit) -> String {
            let p = PlanRules.fit(income: income, split: split, essential: 0, hasEssentials: false).plain
            return "Yours: \(money(income)) gives \(money(p.essential)), \(money(p.optional)) and \(money(p.saving))."
        }
        switch rule.id {
        case PlanRules.split.id: return parts(PlanRules.defaultSplit)
        case PlanRules.saveTen.id: return parts(PlanRules.saveTenSplit)
        case PlanRules.fit.id:
            return "Yours: essentials \(money(fit.essentialNeedCents)), share \(money(fit.plain.essential)). The plan is \(money(fit.fitted.essential)), \(money(fit.fitted.optional)) and \(money(fit.fitted.saving))."
        case PlanRules.fund.id:
            return "Yours: \(plan.fund.months) times \(money(plan.fund.monthlyCents)) is \(money(plan.fund.targetCents)). Saved: \(money(plan.fund.savedCents))."
        case PlanRules.order.id:
            let debts = order.debts.reduce(0) { $0 + $1.cents }, goals = order.goals.reduce(0) { $0 + $1.cents }
            return "Yours: \(money(order.savingCents)) is \(money(debts)) debt, \(money(order.fundCents)) fund, \(money(goals)) goals, \(money(order.investCents)) investing and \(money(order.unallocatedCents)) not placed."
        case PlanRules.debt.id:
            return "Yours: loan payments \(money(plan.loanCents)), against \(money(income * PlanRules.debtPercent / 100))."
        case PlanRules.soon.id: return "Yours: \(money(plan.neededSoonCents))."
        case PlanRules.limits.id:
            return "Yours: optional share \(money(fit.fitted.optional)), limits together \(money(plan.limits.reduce(0) { $0 + $1.limitCents }))."
        case PlanRules.whatIf.id:
            let p = PlanRules.project(monthly: order.investCents, years: 10, percent: 3)
            return "Yours: \(money(order.investCents)) a month for 10 years at 3 percent would be \(money(p.cents))."
        default: return ""
        }
    }
}
