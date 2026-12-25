import MoneyCore
import MoneyUI
import SwiftUI

/// Which part each category belongs to, what is usually spent, and what regular costs set aside.
struct PlanCategoriesCard: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var shell: Shell
    let plan: PlanSummary
    let go: (String) -> Void

    var body: some View {
        let data = store.data
        let categories = data.categories.filter { $0.role != .income }
        Card(title: "Categories") {
            Text(PlanText.months(plan.usual)).quiet()
            Text("Payments of regular costs are left out here and listed below.").quiet()
            ForEach(categories) { c in
                HStack {
                    Text(c.name)
                    Spacer()
                    Amount(plan.usual.lines.first { $0.categoryID == c.id }?.cents ?? 0).monospacedDigit()
                    Picker("Kind of \(c.name)", selection: Binding(
                        get: { data.planKind(of: c.id) ?? .optional },
                        set: { kind in store.change { _ = $0.setPlanKind(kind, for: c.id) } })) {
                        ForEach(PlanKind.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 260)
                }
            }
            if plan.usual.unlabelledCents > 0 {
                Divider()
                HStack {
                    Text("Without a label")
                    Spacer()
                    Amount(plan.usual.unlabelledCents).monospacedDigit()
                    Button("Suggest labels") { shell.showLabelSuggestions() }
                }
            }
        }
        costs
    }

    @ViewBuilder private var costs: some View {
        let book = store.data.costBook(pending: true)
        let mine = book.costs.filter { $0.paidBy != .family }
        if !mine.isEmpty {
            Card(title: "Regular costs") {
                ForEach(mine) { c in
                    ListRow(title: c.name, detail: c.interval > 1
                            ? "\(c.importance.rawValue.capitalized). Should be put by already: \(store.money(book.shouldBePutBy(c, asOf: .now)))"
                            : "\(c.importance.rawValue.capitalized), every month") {
                        Text("\(store.money(book.setAside(c, in: .now))) set aside this month").monospacedDigit()
                    }
                }
                Button("Open subscriptions and bills") { go("Subscriptions") }.buttonStyle(.link)
            }
        }
    }
}

/// The split the plan starts from.
struct PlanSplitCard: View {
    @EnvironmentObject var store: Store
    let plan: PlanSummary
    @State private var editing = false

    var body: some View {
        let settings = store.data.planSettings
        let split = settings.split
        Card(title: "Split") {
            Picker("Split", selection: Binding(get: { settings.splitChoice }, set: { choice in
                if choice == .custom && settings.custom?.isValid != true { editing = true }
                else { store.change { _ = $0.setPlanSplit(choice) } }
            })) {
                Text("50/30/20").tag(PlanSplitChoice.fiftyThirtyTwenty)
                Text("Save 10 percent (50/40/10)").tag(PlanSplitChoice.saveTen)
                Text("My own").tag(PlanSplitChoice.custom)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Text("\(split.essential) percent essentials, \(split.optional) percent optional, \(split.saving) percent saving. What you usually spend on essentials can move these.").quiet()
            if settings.splitChoice == .custom { Button("Change percentages") { editing = true } }
        }
        .sheet(isPresented: $editing) { PlanSplitForm(split: split) }
    }
}

/// Suggested limits beside the budgets there are. Nothing changes until the button is pressed.
struct PlanLimitsCard: View {
    @EnvironmentObject var store: Store
    let plan: PlanSummary

    var body: some View {
        Card(title: "Suggested limits") {
            if plan.limits.isEmpty {
                Text("Limits show once there is usual spending in an optional category.").quiet()
            } else if plan.fit.fitted.optional == 0 {
                Text("The plan has no optional share at the moment, so there are no limits to suggest.").quiet()
            } else {
                ForEach(plan.limits) { limit in
                    ListRow(title: store.category(limit.categoryID)?.name ?? "Category",
                            detail: "Usually \(store.money(limit.usualCents)). Budget now: \(limit.budgetCents.map { store.money($0) } ?? "none")") {
                        Text("Limit \(store.money(limit.limitCents))").monospacedDigit()
                    }
                }
                Button("Use as budgets") { store.change { _ = $0.usePlanBudgets() } }
                    .disabled(!plan.limits.contains { $0.limitCents > 0 && $0.limitCents != $0.budgetCents })
                Text("This sets the limits as budgets. Undo takes them back.").quiet()
            }
        }
    }
}
