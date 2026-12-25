import MoneyCore
import MoneyUI
import SwiftUI

/// Where the saving share goes: debt, the fund up to 4 months, then part to the fund and the rest to goals and investing.
struct PlanOrderCard: View {
    @EnvironmentObject var store: Store
    let plan: PlanSummary
    let go: (String) -> Void
    @State private var debt: PlanDebt?
    @State private var deleting: PlanDebt?
    @State private var investing = false
    @State private var soon = false

    private enum FundPick: Hashable { case none, account(UUID), goal(UUID) }

    var body: some View {
        let current = PlanText.current(plan)
        Card(title: "Order of saving") {
            Text("\(store.money(plan.order.savingCents)) a month to save goes down these steps.").quiet()
            step(.debt, "High-interest debt", current) { debts }
            Divider()
            step(.fund, "Emergency fund", current) { fund }
            Divider()
            step(.goals, "Goals with a date", current) { goals }
            Divider()
            step(.invest, "Investing", current) { invest }
            if plan.order.unallocatedCents > 0 {
                Text("\(store.money(plan.order.unallocatedCents)) of the saving share has no place yet.").quiet()
            }
            if store.data.familyCoversMonthlyCents > 0 {
                Text("Your family covers \(store.money(store.data.familyCoversMonthlyCents)) a month.").quiet()
            }
        }
        .sheet(item: $debt) { PlanDebtForm(debt: $0) }
        .sheet(isPresented: $investing) { PlanInvestForm(settings: store.data.planSettings) }
        .sheet(isPresented: $soon) { PlanSoonForm(cents: store.data.planSettings.neededSoonCents) }
        .confirmDelete("Delete this debt?", item: $deleting, message: { Text($0.name) }) { debt in
            store.change { _ = $0.removePlanDebt(debt.id) }
        }
    }

    private func step(_ step: PlanText.Step, _ title: String, _ current: PlanText.Step,
                      @ViewBuilder content: () -> some View) -> some View {
        let now = step == current
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: "\(step.rawValue).circle\(now ? ".fill" : "")")
                .foregroundStyle(now ? Theme.leaf : Theme.soft).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(title).font(.body.weight(now ? .semibold : .medium))
                    if now { Text("You are here").foregroundStyle(Theme.leaf) }
                }
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Debt

    @ViewBuilder private var debts: some View {
        let list = store.data.planSettings.debts ?? []
        if plan.debtIsHigh {
            Label("Loan payments of \(store.money(plan.loanCents)) a month are more than \(PlanRules.debtPercent) percent of your income.",
                  systemImage: "exclamationmark.circle")
                .foregroundStyle(Theme.clay)
        }
        if list.isEmpty { Text("No debts added.").quiet() }
        ForEach(list) { d in
            let share = plan.order.debts.first { $0.debtID == d.id }?.cents
            var detail = "Owed \(store.money(d.owedCents)), paying \(store.money(d.monthlyCents)) a month"
            if d.highInterest { detail += ", high interest" }
            if let share { detail += ". \(store.money(share)) of saving goes to it this month" }
            return ListRow(title: d.name, detail: detail) {
                Button("Edit") { debt = d }
                Button { deleting = d } label: { Image(systemName: "trash") }.accessibilityLabel("Delete \(d.name)")
            }
        }
        Button("Add a debt") { debt = PlanDebt(name: "", owedCents: 0, monthlyCents: 0, highInterest: false) }
    }

    // MARK: Emergency fund

    @ViewBuilder private var fund: some View {
        let f = plan.fund
        let data = store.data
        let settings = data.planSettings
        let pick = Binding<FundPick>(
            get: {
                if let id = settings.fundGoalID, data.goals.contains(where: { $0.id == id }) { return .goal(id) }
                if let id = settings.fundAccountID, data.accounts.contains(where: { $0.id == id }) { return .account(id) }
                return .none
            },
            set: { new in
                store.change { d in
                    switch new {
                    case .none: d.clearPlanFund()
                    case .account(let id): d.setPlanFund(account: id)
                    case .goal(let id): d.setPlanFund(goal: id)
                    }
                }
            })
        HStack(spacing: 18) {
            Picker("Held in", selection: pick) {
                Text("Not chosen").tag(FundPick.none)
                ForEach(data.accounts) { Text("Account: \($0.name)").tag(FundPick.account($0.id)) }
                ForEach(data.goals) { Text("Goal: \($0.name)").tag(FundPick.goal($0.id)) }
            }
            .fixedSize()
            Picker("Months", selection: Binding(get: { f.months }, set: { m in store.change { _ = $0.setPlanFundMonths(m) } })) {
                ForEach(Array(f.allowed), id: \.self) { Text("\($0)").tag($0) }
            }
            .fixedSize()
        }
        if f.ownChoice {
            Text("Fewer than \(PlanRules.fundMonthsRange.lowerBound) months is your own choice, open to you because your family pays some costs.").quiet()
        }
        if f.targetCents == 0 {
            Text("The target shows once there is a complete month of spending or a regular cost.").quiet()
        } else {
            Text("\(store.money(f.savedCents)) of \(store.money(f.targetCents)), which is \(f.months) months of \(store.money(f.monthlyCents)).")
                .monospacedDigit()
            ProgressLine(fraction: Double(f.savedCents) / Double(f.targetCents))
            if let tenths = f.coveredTenths { Text("Covers \(PlanText.tenths(tenths)) months now.").quiet() }
            // Only when what a month costs is known, and the target is above the first part.
            if f.savedCents < f.targetCents, f.months > PlanRules.fundMonthsRange.lowerBound, f.ready || f.shortCents > 0 {
                Text("The first \(PlanRules.fundMonthsRange.lowerBound) months come first. After that, half of what is left goes here and the rest moves on.")
                    .quiet().fixedSize(horizontal: false, vertical: true)
            }
            if f.savedCents >= f.targetCents {
                Text("The fund is full.").quiet()
            } else if let full = f.fullDate {
                Text("\(store.money(plan.order.fundCents)) this month. Full around \(monthName(full)) at this pace.").quiet()
            } else {
                Text("Nothing goes to it this month, so there is no date.").quiet()
            }
        }
    }

    // MARK: Goals

    @ViewBuilder private var goals: some View {
        if plan.order.goals.isEmpty { Text("No goals are waiting for money.").quiet() }
        ForEach(plan.order.goals, id: \.goalID) { share in
            if let goal = store.data.goals.first(where: { $0.id == share.goalID }) {
                VStack(alignment: .leading, spacing: 4) {
                    ListRow(title: goal.name, detail: "By \(monthName(goal.due)), needs \(store.money(share.neededCents)) a month") {
                        Text("\(store.money(share.cents)) this month").monospacedDigit()
                    }
                    if share.late {
                        Label("Late: its month has come.", systemImage: "exclamationmark.circle").foregroundStyle(Theme.clay)
                    }
                }
            }
        }
        Button("Open goals") { go("Goals") }.buttonStyle(.link)
    }

    // MARK: Investing

    @ViewBuilder private var invest: some View {
        let order = plan.order
        let settings = store.data.planSettings
        Text("\(store.money(order.investCents)) a month").font(Theme.figureRow)
        if plan.fit.gapCents > 0 {
            Text("There is nothing to invest while essentials are above your income.").quiet()
        } else {
            if order.openDebtCents > 0 {
                Text("Missing first: \(store.money(order.openDebtCents)) of high-interest debt to pay off.").quiet()
            }
            if !plan.fund.ready {
                if plan.fund.shortCents > 0 {
                    Text("Missing first: \(store.money(plan.fund.shortCents)) more in the emergency fund, to cover \(min(plan.fund.months, PlanRules.fundMonthsRange.lowerBound)) months.").quiet()
                } else {
                    Text("Missing first: a complete month of transactions, to know what a month costs.").quiet()
                }
            }
        }
        if order.investIsOwn {
            Text("This is your own amount. Your reason: \(order.investReason ?? "")").fixedSize(horizontal: false, vertical: true)
            if (settings.investCents ?? 0) > order.investCents { Text("It is limited to the saving share.").quiet() }
        }
        HStack(spacing: 8) {
            Button("Set my own amount") { investing = true }
            if settings.investCents != nil { Button("Back to the rule") { store.change { _ = $0.setPlanInvest(nil) } } }
        }
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Money needed within \(PlanRules.soonYears) years: \(store.money(plan.neededSoonCents)). It is not money for investing.")
                .fixedSize(horizontal: false, vertical: true)
            Button("Set other needs") { soon = true }
        }
        Text("This counts goals dated within \(PlanRules.soonYears) years, the fund aside, and \(store.money(settings.neededSoonCents ?? 0)) you added. Goals take their monthly amount before investing; other needs you add are shown here only.").quiet()
    }
}
