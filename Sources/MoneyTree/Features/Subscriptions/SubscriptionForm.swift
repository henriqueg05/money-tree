import MoneyCore
import MoneyUI
import SwiftUI

extension Store {
    /// The merchants money has gone to, by name, with `chosen` among them.
    func merchants(with chosen: String?) -> [(key: String, name: String)] {
        var names: [String: String] = [:]
        for t in data.transactions where t.cents < 0 && !t.isTransfer {
            let key = t.text.merchantKey
            if names[key] == nil { names[key] = derived.name(t.text) }
        }
        if let chosen, names[chosen] == nil { names[chosen] = chosen.capitalized }
        return names.map { (key: $0.key, name: $0.value) }.sorted { ($0.name, $0.key) < ($1.name, $1.key) }
    }
}

/// A subscription added from a payment, filled in from it.
struct SubscriptionFromRow: View {
    @EnvironmentObject var store: Store
    let row: Transaction

    var body: some View {
        SubscriptionForm(draft: .subscription(from: row, name: store.derived.name(row.text), in: store.data), row: row)
    }
}

/// The short form of a new subscription. With `row`, saving also gives that payment the label.
struct SubscriptionForm: View {
    @EnvironmentObject var store: Store
    @State private var draft: CostDraft
    private let row: Transaction?
    /// The payment the next date is counted from, and what was last filled in from a payment.
    @State private var paidOn: Date?
    @State private var filledName: String
    @State private var filledCents: Int?
    @State private var filledDate: Date
    /// Changes when the amount is filled in, so that its field shows it.
    @State private var fills = 0
    /// Whether the merchant's other payments get the Subscriptions label too.
    @State private var labelOthers = true

    init(draft: CostDraft, row: Transaction? = nil) {
        self.row = row
        _draft = State(initialValue: draft)
        _paidOn = State(initialValue: row?.date)
        _filledName = State(initialValue: draft.name)
        _filledCents = State(initialValue: draft.cents)
        _filledDate = State(initialValue: draft.date)
    }

    var body: some View {
        let merchants = store.merchants(with: draft.matchKey)
        let old = store.data.cost(covering: draft.matchKey ?? draft.name.merchantKey)
        EditSheet(title: "New subscription", ok: draft.isValid) {
            TextField("Name", text: $draft.name)
            MoneyField(title: "Amount (€)", cents: $draft.cents).id(fills)
            Picker("Every", selection: $draft.everyMonths) {
                if ![1, 3, 6, 12].contains(draft.everyMonths) { Text("\(draft.everyMonths) months").tag(draft.everyMonths) }
                Text("Monthly").tag(1)
                Text("Every 3 months").tag(3)
                Text("Every 6 months").tag(6)
                Text("Yearly").tag(12)
            }
            DatePicker("Next date", selection: $draft.date, displayedComponents: .date)
            Picker("Who pays", selection: $draft.paidBy) {
                ForEach(RegularCost.Payer.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }
            if draft.paidBy == .shared { MoneyField(title: "My part (€)", cents: $draft.myPartCents) }
            Picker("Paid to", selection: $draft.matchKey) {
                Text("None").tag(String?.none)
                ForEach(merchants, id: \.key) { Text($0.name).tag(String?.some($0.key)) }
            }
            if let row, !store.derived.others(like: row).isEmpty {
                Toggle("Label the merchant's other payments too", isOn: $labelOthers)
            }
            if let old { Text("You already have this one as \(old.name). Saving changes it.").quiet() }
            else if draft.matchKey == nil && draft.paidBy != .family
                        && !merchants.contains(where: { $0.key == draft.name.merchantKey }) {
                Text("Payments cannot be recognised until you choose who is paid.").quiet()
            }
        } save: {
            let cost = draft.subscription(in: store.data)
            store.change { _ = $0.addSubscription(cost, payment: row?.id, others: labelOthers) }
        }
        .onChange(of: draft.matchKey) { _, key in fill(from: key) }
        .onChange(of: draft.everyMonths) { old, new in
            guard let paidOn, draft.date == CostDraft.next(after: paidOn, every: old) else { return }
            draft.date = CostDraft.next(after: paidOn, every: new)
            filledDate = draft.date
        }
    }

    /// Fills what the owner has not typed from the merchant's latest payment.
    private func fill(from key: String?) {
        guard let key, let last = store.data.transactions
            .filter({ $0.cents < 0 && !$0.isTransfer && $0.text.merchantKey == key })
            .max(by: { $0.date < $1.date }) else { return }
        if draft.name.isEmpty || draft.name == filledName {
            draft.name = store.derived.name(last.text)
            filledName = draft.name
        }
        if draft.cents == nil || draft.cents == filledCents {
            draft.cents = -last.cents
            filledCents = draft.cents
            fills += 1
        }
        if draft.date == filledDate {
            paidOn = last.date
            draft.date = CostDraft.next(after: last.date, every: draft.everyMonths)
            filledDate = draft.date
        }
    }
}
