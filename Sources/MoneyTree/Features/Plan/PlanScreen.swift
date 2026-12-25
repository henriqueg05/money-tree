import MoneyCore
import MoneyUI
import SwiftUI

/// Income first, then what it allows: the split, this month, the order of saving, and how it is worked out.
struct PlanScreen: View {
    @EnvironmentObject var store: Store
    var go: (String) -> Void = { _ in }
    @State private var editing: PlanIncome?
    @State private var deleting: PlanIncome?

    var body: some View {
        let data = store.data
        let plan = data.plan()
        let proposals = data.planProposals()
        Page(title: "Plan") {
            Button("Add income") { editing = PlanIncome(name: "", kind: .allowance, cents: 0, day: 1) }
        } content: {
            if plan.incomes.isEmpty {
                Card {
                    EmptyState(title: "What money reaches your account?",
                               text: "Add your allowance, pay or grant. The plan starts from it.")
                }
                proposed(proposals)
            } else {
                incomeCard(plan)
                proposed(proposals)
                sentence(plan)
                PlanMonthCard(plan: plan)
                PlanOrderCard(plan: plan, go: go)
                PlanCategoriesCard(plan: plan, go: go)
                PlanSplitCard(plan: plan)
                PlanLimitsCard(plan: plan)
                PlanInvestingCard(plan: plan)
                PlanRulesCard(plan: plan)
            }
        }
        .sheet(item: $editing) { PlanIncomeForm(income: $0) }
        .confirmDelete("Delete this income?", item: $deleting, message: { Text($0.name) }) { income in
            store.change { _ = $0.removePlanIncome(income.id) }
        }
    }

    // MARK: Income

    private func incomeCard(_ plan: PlanSummary) -> some View {
        Card(title: "Income") {
            ForEach(plan.incomes) { amount in
                row(amount)
                if amount.id != plan.incomes.last?.id { Divider() }
            }
            if plan.extraYearCents > 0 {
                Text("Holiday and Christmas pay: \(store.money(plan.extraYearCents)) a year. It is kept apart and never counted as monthly money.")
                    .quiet()
            }
        }
    }

    private func row(_ amount: PlanIncomeAmount) -> some View {
        let income = amount.income
        let ended = income.end.map { $0 < PlanMonth(.now) } ?? false
        var detail = "\(PlanText.kind(income.kind)), day \(income.day)"
        if let end = income.end { detail += ", \(ended ? "ended" : "until") \(monthName(PlanText.date(end)))" }
        return VStack(alignment: .leading, spacing: 4) {
            ListRow(title: income.name, detail: detail) {
                Amount(amount.cents).monospacedDigit()
                Button("Edit") { editing = income }
                Button { deleting = income } label: { Image(systemName: "trash") }.accessibilityLabel("Delete \(income.name)")
            }
            if income.kind == .irregular && !ended {
                if case .lowestOf(let months) = amount.basis {
                    Text("Counts the lowest of the last \(months == 1 ? "1 complete month" : "\(months) complete months") with transactions.").quiet()
                } else {
                    Text("Counts the amount you typed. Once rows are found, the lowest of the last three complete months counts.").quiet()
                }
            }
        }
    }

    @ViewBuilder private func proposed(_ proposals: [PlanProposal]) -> some View {
        if !proposals.isEmpty {
            Card(title: "Money that comes in again and again") {
                Text("Nothing here counts until you add it.").quiet()
                ForEach(proposals.prefix(4)) { p in
                    ListRow(title: p.name, detail: "Around day \(p.day)") {
                        Amount(p.cents).monospacedDigit()
                        Button("Add as income") {
                            editing = PlanIncome(name: p.name, kind: .allowance, cents: p.cents, day: p.day, matchText: p.key)
                        }
                    }
                }
            }
        }
    }

    // MARK: The plan in one sentence

    private func sentence(_ plan: PlanSummary) -> some View {
        let parts = plan.fit.fitted
        return Card(title: "Your month") {
            if plan.fit.gapCents > 0 {
                Label("Essentials are \(store.money(plan.fit.gapCents)) a month above your income. There is nothing to invest.",
                      systemImage: "exclamationmark.circle")
                    .foregroundStyle(Theme.clay)
            }
            Text("From \(store.money(plan.incomeCents)): \(store.money(parts.essential)) for essentials, \(store.money(parts.optional)) to enjoy, \(store.money(parts.saving)) to save.")
                .font(Theme.figureStat).fixedSize(horizontal: false, vertical: true)
            if let message = plan.fit.message, plan.fit.gapCents == 0 { Text(message).quiet() }
            Text(PlanText.months(plan.usual)).quiet()
            if let twice = PlanText.countedTwice(store.derived.costQuestions()) {
                Label(twice, systemImage: "exclamationmark.circle").foregroundStyle(Theme.clay)
            }
        }
    }
}

/// Planned against real this month, in one bar.
struct PlanMonthCard: View {
    @EnvironmentObject var store: Store
    let plan: PlanSummary

    private var parts: [(name: String, planned: Int, real: Int, color: Color)] {
        let m = plan.month
        return [("Essentials", m.planned.essential, m.real.essential, Theme.bark),
                ("Optional", m.planned.optional, m.real.optional, Theme.bark),
                ("Saving", m.planned.saving, m.real.saving, Theme.leaf)]
    }

    var body: some View {
        let month = plan.month
        Card(title: "This month") {
            bar
            HStack(alignment: .top, spacing: 18) {
                ForEach(parts, id: \.name) { p in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(p.name).font(.body.weight(.medium))
                        Text("\(store.money(p.real)) of \(store.money(p.planned))").monospacedDigit()
                        if p.real > p.planned { Text("\(store.money(p.real - p.planned)) above the plan").quiet() }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if month.reservedCents > 0 {
                Text("\(store.money(month.reservedCents)) is still to be paid this month, so it is not free money.").quiet()
            }
            Text("Left to spend: \(store.money(month.leftCents)), \(store.money(month.perDayCents)) a day until \(PlanText.day(month.nextIncome)).")
                .monospacedDigit()
        }
    }

    /// Each part is as wide as its share of the plan, and fills as it is used.
    private var bar: some View {
        let total = max(1, parts.reduce(0) { $0 + $1.planned })
        let shown = parts.filter { $0.planned > 0 }
        return GeometryReader { g in
            let room = g.size.width - CGFloat(max(0, shown.count - 1)) * 4
            HStack(spacing: 4) {
                ForEach(shown, id: \.name) { p in
                    ProgressLine(fraction: p.real > 0 ? Double(p.real) / Double(p.planned) : 0, color: p.real > 0 ? p.color : Theme.line)
                        .frame(width: max(0, room * CGFloat(p.planned) / CGFloat(total)))
                }
            }
        }
        .frame(height: 7)
        .accessibilityHidden(true)
    }
}
