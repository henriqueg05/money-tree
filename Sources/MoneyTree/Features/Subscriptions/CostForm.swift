import MoneyCore
import MoneyUI
import SwiftUI

struct CostForm: View {
    @EnvironmentObject var store: Store
    @State var draft: CostDraft

    private var months: [Date] {
        let cal = Calendar.current
        let this = cal.dateInterval(of: .month, for: .now)!.start
        var list = (-12...24).map { cal.date(byAdding: .month, value: $0, to: this)! }
        let chosen = cal.dateInterval(of: .month, for: draft.date)!.start
        if !list.contains(chosen) { list = (list + [chosen]).sorted() }
        return list
    }

    var body: some View {
        let merchants = store.merchants(with: draft.matchKey)
        let recognised = draft.matchKey != nil || merchants.contains { $0.key == draft.name.merchantKey }
        EditSheet(title: draft.original == nil ? "New regular cost" : "Edit regular cost", ok: draft.isValid) {
            TextField("Name", text: $draft.name)
            MoneyField(title: "Amount (€)", cents: $draft.cents)
            Picker("Every", selection: $draft.everyMonths) {
                ForEach(RegularCost.intervals, id: \.self) { Text($0 == 1 ? "Month" : $0 == 12 ? "Year" : "\($0) months").tag($0) }
            }
            if draft.everyMonths == 12 { Toggle("Only the month is known", isOn: $draft.monthOnly) }
            if draft.everyMonths == 12 && draft.monthOnly {
                Picker("Next due in", selection: Binding(get: { Calendar.current.dateInterval(of: .month, for: draft.date)!.start },
                                                         set: { draft.date = $0 })) {
                    ForEach(months, id: \.self) { Text(monthName($0)).tag($0) }
                }
            } else {
                DatePicker("Next date", selection: $draft.date, displayedComponents: .date)
            }
            Picker("Category", selection: $draft.categoryID) {
                Text("None").tag(UUID?.none)
                ForEach(store.data.categories.filter { $0.role != .income }) { Text($0.name).tag(UUID?.some($0.id)) }
            }
            Picker("Need", selection: $draft.importance) {
                ForEach(RegularCost.Importance.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }
            Picker("Who pays", selection: $draft.paidBy) {
                ForEach(RegularCost.Payer.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }
            if draft.paidBy == .shared { MoneyField(title: "My part (€)", cents: $draft.myPartCents) }
            if draft.everyMonths > 1 && draft.paidBy != .family {
                MoneyField(title: "Already put by (€)", cents: $draft.alreadyPutByCents)
            }
            Picker("Paid to", selection: $draft.matchKey) {
                Text("None").tag(String?.none)
                ForEach(merchants, id: \.key) { Text($0.name).tag(String?.some($0.key)) }
            }
            if !recognised && draft.paidBy != .family {
                Text("Payments cannot be recognised until you choose who is paid.").quiet()
            }
        } save: {
            let cost = draft.cost()
            store.change { _ = $0.saveCost(cost) }
        }
    }
}
