import MoneyCore
import MoneyUI
import SwiftUI

struct SubscriptionsScreen: View {
    @EnvironmentObject var store: Store
    var body: some View {
        let subs = store.derived.charges().list
        Page(title: "Subscriptions and bills") { EmptyView() } content: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Amount(subs.reduce(0) { $0 + $1.yearlyCents }).font(Theme.figureTotal)
                Text("a year at today's prices").quiet()
            }
            Card {
                if subs.isEmpty { EmptyState(title: "Nothing regular found", text: "These appear on their own once a merchant has charged you a similar amount at a steady interval, three times.") }
                ForEach(subs) { s in
                    ListRow(title: s.name, detail: "\(s.period), next around \(s.next.formatted(.dateTime.day().month(.wide)))") {
                        if s.priceRise {
                            Label("Up from \(store.money(s.previousCents))", systemImage: "arrow.up.right").foregroundStyle(Theme.clay)
                        }
                        Amount(s.cents).monospacedDigit().frame(width: 100, alignment: .trailing)
                        Button("Not regular") { store.change { $0.ignoredSubscriptions.append(s.key) } }
                    }
                    if s.id != subs.last?.id { Divider() }
                }
            }
        }
    }
}
