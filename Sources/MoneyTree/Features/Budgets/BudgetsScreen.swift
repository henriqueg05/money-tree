import MoneyCore
import MoneyUI
import SwiftUI

struct BudgetsScreen: View {
    @EnvironmentObject var store: Store
    @State private var month = Date.now
    @State private var editing: MoneyCore.Category?
    var body: some View {
        let spent = store.derived.month(month).byCategory
        let set = store.data.categories.filter { $0.budgetCents != nil }
        Page(title: "Budgets") { MonthPicker(month: $month) } content: {
            Card {
                if set.isEmpty { EmptyState(title: "No budgets yet", text: "Pick two or three categories you want to keep an eye on. You do not need one for everything.") }
                ForEach(set) { c in
                    let used = spent[c.id] ?? 0, limit = c.budgetCents ?? 0
                    let f = limit > 0 ? Double(used) / Double(limit) : 1
                    Button { editing = c } label: {
                        VStack(spacing: 8) {
                            HStack {
                                Label(c.name, systemImage: c.symbol)
                                Spacer()
                                Text(used <= limit ? "\(store.money(limit - used)) left" : "\(store.money(used - limit)) over")
                                    .foregroundStyle(used <= limit ? Theme.soft : Theme.clay)
                                    .monospacedDigit().frame(minWidth: 110, alignment: .trailing)
                                Text("\(store.money(used)) of \(store.money(limit))").monospacedDigit().frame(minWidth: 190, alignment: .trailing)
                            }
                            ProgressLine(fraction: f, color: f > 1 ? Theme.clay : Theme.leaf)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).padding(.vertical, 4)
                }
            }
            let free = store.data.categories.filter { $0.budgetCents == nil && $0.role != .income }
            if !free.isEmpty {
                Menu("Add a budget") { ForEach(free) { c in Button(c.name) { editing = c } } }.fixedSize()
            }
        }
        .sheet(item: $editing) { BudgetForm(category: $0) }
    }
}

struct BudgetForm: View {
    @EnvironmentObject var store: Store
    let category: MoneyCore.Category
    @State private var cents: Int?
    init(category: MoneyCore.Category) { self.category = category; _cents = State(initialValue: category.budgetCents) }
    var body: some View {
        EditSheet(title: "\(category.name) budget", ok: true) {
            MoneyField(title: "Each month (€)", cents: $cents)
            Text("Leave it empty to remove the budget.").quiet()
        } save: {
            store.change { d in
                if let i = d.categories.firstIndex(where: { $0.id == category.id }) { d.categories[i].budgetCents = cents == 0 ? nil : cents.map(abs) }
            }
        }
    }
}
