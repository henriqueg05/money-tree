import MoneyCore
import MoneyUI
import SwiftUI

/// Adds or edits a category. With `row`, a new one is also applied to that row's merchant.
struct CategoryForm: View {
    @EnvironmentObject var store: Store
    let existing: MoneyCore.Category?
    var row: Transaction?
    @State private var name: String
    @State private var symbol: String
    @State private var tax: TaxSector?
    @State private var oneResult = false

    private static let symbols = ["cart", "fork.knife", "tram", "car", "house", "bolt", "cross.case", "graduationcap", "repeat", "bag",
                                  "ticket", "dice", "person.2", "banknote", "building.columns", "arrow.down.circle", "square.grid.2x2",
                                  "gift", "airplane", "pawprint", "heart"]

    init(existing: MoneyCore.Category?, row: Transaction? = nil) {
        self.existing = existing; self.row = row
        _name = State(initialValue: existing?.name ?? "")
        _symbol = State(initialValue: existing?.symbol ?? "square.grid.2x2")
        _tax = State(initialValue: existing?.tax)
    }

    private var taken: Bool { store.data.categories.contains { $0.id != existing?.id && $0.name.folded == name.folded } }

    var body: some View {
        let choices = Self.symbols.contains(symbol) ? Self.symbols : [existing?.symbol ?? symbol] + Self.symbols
        EditSheet(title: existing == nil ? "New category" : "Edit category", ok: !name.folded.isEmpty && !taken) {
            TextField("Name", text: $name)
            if name.folded.isEmpty { Text("Give it a name to save.").quiet() }
            else if taken { Text("Another category already has this name.").foregroundStyle(Theme.clay) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 34), spacing: 6)], spacing: 6) {
                ForEach(choices, id: \.self) { s in
                    let on = s == symbol
                    Button { symbol = s } label: {
                        Image(systemName: s).frame(width: 32, height: 28)
                            .foregroundStyle(on ? Theme.leaf : Theme.ink)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(on ? Theme.leaf : Theme.line, lineWidth: on ? 2 : 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Symbol \(s)").accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            Picker("IRS sector", selection: $tax) {
                Text("None").tag(TaxSector?.none)
                ForEach(TaxSector.allCases) { Text($0.rawValue).tag(TaxSector?.some($0)) }
            }
            Toggle("Count as one result", isOn: $oneResult)
            Text("Money in and out of it counts only as the month's net.").quiet()
        } save: {
            store.change { d in
                if let c = existing {
                    let was = d.countsAsOneResult(c.id)
                    d.updateCategory(c.id, name: name, symbol: symbol, tax: tax)
                    if oneResult != was { d.setCountsAsOneResult(oneResult, for: c.id) }
                } else if let id = d.addCategory(name: name, symbol: symbol, tax: tax) {
                    if oneResult { d.setCountsAsOneResult(true, for: id) }
                    if let row { d.assign([row.id], to: id, always: true) }
                }
            }
        }
        .onAppear {
            if let c = existing { oneResult = store.data.countsAsOneResult(c.id) }
        }
    }
}
