import MoneyCore
import MoneyUI
import SwiftUI

struct InvestmentsScreen: View {
    @EnvironmentObject var store: Store
    @State private var editing: Holding?
    var body: some View {
        let h = store.data.holdings
        let cost = h.reduce(0) { $0 + $1.costCents }, value = store.data.investedCents
        Page(title: "Investments") { Button("Add a holding") { editing = Holding(name: "", quantity: 1, costCents: 0, valueCents: 0) }.buttonStyle(.borderedProminent) } content: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Amount(value).font(Theme.figureTotal)
                Text("\(store.money(value - cost, sign: true)) against what you paid").foregroundStyle(value >= cost ? Theme.green : Theme.clay)
            }
            Card {
                if h.isEmpty { EmptyState(title: "No holdings yet", text: "Add funds, shares, Certificados de Aforro or a PPR. You type the current value, so no price service learns what you own.") }
                ForEach(h) { x in
                    ListRow(title: x.name, detail: "Paid \(store.money(x.costCents)), value from \(x.updated.formatted(.dateTime.day().month().year()))",
                            action: { editing = x }) {
                        let gain = x.valueCents - x.costCents
                        Text(x.costCents > 0 ? String(format: "%+.1f%%", Double(gain) / Double(x.costCents) * 100) : "")
                            .foregroundStyle(gain >= 0 ? Theme.green : Theme.clay).monospacedDigit()
                        Amount(x.valueCents).monospacedDigit().frame(width: 120, alignment: .trailing)
                    }
                    if x.id != h.last?.id { Divider() }
                }
            }
        }
        .sheet(item: $editing) { HoldingForm(holding: $0) }
    }
}

struct HoldingForm: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State var holding: Holding
    @State private var cost: Int?
    @State private var value: Int?
    init(holding: Holding) {
        _holding = State(initialValue: holding)
        _cost = State(initialValue: holding.costCents == 0 ? nil : holding.costCents); _value = State(initialValue: holding.valueCents == 0 ? nil : holding.valueCents)
    }
    var body: some View {
        EditSheet(title: "Holding", ok: !holding.name.isEmpty && value != nil) {
            TextField("Name", text: $holding.name)
            TextField("Units", value: $holding.quantity, format: .number)
            MoneyField(title: "Total paid (€)", cents: $cost)
            MoneyField(title: "Total value today (€)", cents: $value)
            if store.data.holdings.contains(where: { $0.id == holding.id }) {
                Button("Delete this holding", role: .destructive) { store.change { $0.holdings.remove(id: holding.id) }; dismiss() }
            }
        } save: {
            holding.costCents = abs(cost ?? 0); holding.valueCents = abs(value ?? 0); holding.updated = .now
            store.change { $0.holdings.upsert(holding) }
        }
    }
}
