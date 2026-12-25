import MoneyCore
import MoneyUI
import SwiftUI

struct PlanIncomeForm: View {
    @EnvironmentObject var store: Store
    @State private var income: PlanIncome
    @State private var cents: Int?

    init(income: PlanIncome) {
        _income = State(initialValue: income)
        _cents = State(initialValue: income.cents == 0 ? nil : income.cents)
    }

    private var months: [PlanMonth] {
        let cal = Calendar.current
        let list = (-12...60).map { PlanMonth(cal.date(byAdding: .month, value: $0, to: cal.dateInterval(of: .month, for: .now)!.start)!) }
        guard let end = income.end, !list.contains(end) else { return list }
        return (list + [end]).sorted()
    }

    var body: some View {
        let isNew = !(store.data.planSettings.incomes ?? []).contains { $0.id == income.id }
        let amount = cents.map { abs($0) } ?? 0
        let ok = !income.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && amount > 0 && amount <= PlanRules.maxCents
        EditSheet(title: isNew ? "New income" : "Edit income", ok: ok) {
            TextField("Name", text: $income.name)
            Picker("Kind", selection: Binding(get: { income.kind }, set: { income.kindName = $0.rawValue })) {
                ForEach(PlanIncome.Kind.allCases, id: \.self) { Text(PlanText.kind($0)).tag($0) }
            }
            MoneyField(title: "Reaches the account (€)", cents: $cents)
            Picker("Day of the month", selection: $income.day) {
                ForEach(1...31, id: \.self) { Text("\($0)").tag($0) }
            }
            Toggle("Stops after a month", isOn: Binding(get: { income.end != nil },
                                                        set: { income.end = $0 ? PlanMonth(.now) : nil }))
            if income.end != nil {
                Picker("Last month", selection: $income.end) {
                    ForEach(months, id: \.self) { Text(monthName(PlanText.date($0))).tag(PlanMonth?.some($0)) }
                }
            }
            if income.kind == .salary {
                Toggle("Holiday and Christmas pay (14 payments a year)",
                       isOn: Binding(get: { income.extraPays == true }, set: { income.extraPays = $0 ? true : nil }))
            }
            if income.kind == .irregular {
                TextField("Words that find its rows", text: Binding(get: { income.matchText ?? "" },
                                                                    set: { income.matchText = $0.isEmpty ? nil : $0 }))
                Text("The plan counts the lowest of the last three complete months of rows with these words.").quiet()
            }
        } save: {
            var saved = income
            saved.cents = amount
            if saved.kind != .salary { saved.extraPays = nil }
            store.change { _ = $0.savePlanIncome(saved) }
        }
    }
}

struct PlanDebtForm: View {
    @EnvironmentObject var store: Store
    @State private var debt: PlanDebt
    @State private var owed: Int?
    @State private var monthly: Int?

    init(debt: PlanDebt) {
        _debt = State(initialValue: debt)
        _owed = State(initialValue: debt.owedCents == 0 ? nil : debt.owedCents)
        _monthly = State(initialValue: debt.monthlyCents == 0 ? nil : debt.monthlyCents)
    }

    var body: some View {
        let ok = !debt.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && owed != nil
            && abs(owed ?? 0) <= PlanRules.maxCents && abs(monthly ?? 0) <= PlanRules.maxCents
        EditSheet(title: "Debt", ok: ok) {
            TextField("Name", text: $debt.name)
            MoneyField(title: "Still owed (€)", cents: $owed)
            MoneyField(title: "Paid each month (€)", cents: $monthly)
            Toggle("High interest", isOn: $debt.highInterest)
            Text("Credit cards and overdrafts usually are.").quiet()
        } save: {
            var saved = debt
            saved.owedCents = abs(owed ?? 0); saved.monthlyCents = abs(monthly ?? 0)
            store.change { _ = $0.savePlanDebt(saved) }
        }
    }
}

struct PlanInvestForm: View {
    @EnvironmentObject var store: Store
    @State private var cents: Int?
    @State private var reason: String

    init(settings: PlanSettings) {
        _cents = State(initialValue: settings.investCents)
        _reason = State(initialValue: settings.investReason ?? "")
    }

    var body: some View {
        let why = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        EditSheet(title: "My own amount to invest", ok: cents != nil && abs(cents ?? 0) <= PlanRules.maxCents && !why.isEmpty) {
            MoneyField(title: "A month (€)", cents: $cents)
            TextField("Why", text: $reason)
            Text("Your reason stays visible beside the amount. It cannot be more than the saving share.").quiet()
        } save: {
            let amount = abs(cents ?? 0)
            store.change { _ = $0.setPlanInvest(amount, reason: why) }
        }
    }
}

struct PlanSoonForm: View {
    @EnvironmentObject var store: Store
    @State var cents: Int?

    var body: some View {
        EditSheet(title: "Money needed soon", ok: abs(cents ?? 0) <= PlanRules.maxCents) {
            MoneyField(title: "Within 5 years, beyond goals (€)", cents: $cents)
        } save: {
            let amount = abs(cents ?? 0)
            store.change { _ = $0.setPlanNeededSoon(amount) }
        }
    }
}

struct PlanSplitForm: View {
    @EnvironmentObject var store: Store
    @State private var split: PlanSplit

    init(split: PlanSplit) { _split = State(initialValue: split) }

    var body: some View {
        let total = split.essential + split.optional + split.saving
        EditSheet(title: "My own percentages", ok: split.isValid) {
            field("Essentials", $split.essential)
            field("Optional", $split.optional)
            field("Saving", $split.saving)
            Text("They add to \(total). They must add to 100.").quiet()
        } save: {
            let chosen = split
            store.change { _ = $0.setPlanSplit(.custom, custom: chosen) }
        }
    }

    private func field(_ title: String, _ value: Binding<Int>) -> some View {
        Stepper(value: value, in: 0...100, step: 5) {
            TextField("\(title) (percent)", value: value, format: .number)
        }
    }
}
