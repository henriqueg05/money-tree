import MoneyCore
import MoneyUI
import SwiftUI

/// What is being marked as cancelled: a regular cost, or a subscription by its merchant.
struct CancelDraft: Identifiable {
    let id = UUID()
    var name: String
    var costID: UUID?
    var key: String?
}

struct CancelSheet: View {
    @EnvironmentObject var store: Store
    let draft: CancelDraft
    @State private var date = Date.now
    @State private var hasPaidUntil = false
    @State private var paidUntil = Date.now

    var body: some View {
        EditSheet(title: "Mark \(draft.name) as cancelled", ok: true) {
            DatePicker("Cancelled on", selection: $date, displayedComponents: .date)
            Toggle("Paid until a later date", isOn: $hasPaidUntil)
            if hasPaidUntil { DatePicker("Paid until", selection: $paidUntil, displayedComponents: .date) }
            Text("Money Tree does not cancel anything at \(draft.name).").quiet()
        } save: {
            let until = hasPaidUntil ? paidUntil : nil
            store.change {
                if let id = draft.costID { $0.cancelCost(id, on: date, paidUntil: until) }
                else if let key = draft.key { $0.cancelSubscription(key, on: date, paidUntil: until) }
            }
        }
    }
}
