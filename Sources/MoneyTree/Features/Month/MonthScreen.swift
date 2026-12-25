import MoneyCore
import MoneyUI
import SwiftUI

struct MonthScreen: View {
    @EnvironmentObject var store: Store
    @Environment(\.monthNow) private var now
    @State private var picked: Date?

    var body: some View {
        let months = store.data.reviewMonths(now: now ?? .now)
        let month = picked.flatMap { months.contains($0) ? $0 : nil } ?? months.first
        Page(title: "Month in review") { EmptyView() } content: {
            if let month {
                HStack(alignment: .top, spacing: Theme.sectionSpacing) {
                    list(months, shown: month).frame(width: 180).fixedSize(horizontal: false, vertical: true)
                    review(month)
                }
                .onAppear { store.showReview(month) }
                .onChange(of: month) { _, new in store.showReview(new) }
            } else {
                Card { EmptyState(title: "No review yet", text: "A month's review appears once the month is over and has transactions.") }
            }
        }
    }

    private func list(_ months: [Date], shown: Date) -> some View {
        Card {
            ForEach(months, id: \.self) { m in
                Button { picked = m } label: {
                    Text(monthName(m))
                        .fontWeight(m == shown ? .semibold : .regular)
                        .foregroundStyle(m == shown ? Theme.leaf : Theme.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(m == shown ? .isSelected : [])
            }
        }
    }

    private func review(_ month: Date) -> some View {
        let r = store.data.monthReview(month, now: now ?? .now)
        let money = { (cents: Int) in store.money(cents) }
        return VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
            Card(title: monthName(month)) {
                HStack(alignment: .top, spacing: 28) {
                    figure("Came in", r.income).foregroundStyle(Theme.leaf)
                    figure("Went out", r.spent)
                    figure("Kept", r.kept)
                }
                Text(MonthText.totals(r, money: money))
                Text(MonthText.kept(r, money: money))
                if r.putByCents > 0 { Text(MonthText.putBy(r.putByCents, money: money)).quiet() }
            }
            if !r.costs.isEmpty {
                Card(title: "Regular costs") {
                    ForEach(Array(r.costs.enumerated()), id: \.offset) { _, c in
                        ListRow(title: c.name, detail: MonthText.cost(c, money: money)) {
                            if c.state == .unpaid {
                                Label("Not paid", systemImage: "exclamationmark.circle").foregroundStyle(Theme.clay)
                            }
                        }
                    }
                }
            }
            Card(title: "Largest changes") {
                if !r.complete {
                    Text(MonthText.partial).quiet()
                } else if r.usualMonths < 2 {
                    Text(MonthText.noHistory).quiet()
                } else {
                    Text(MonthText.usual(months: r.usualMonths)).quiet()
                    if r.changes.isEmpty { Text(MonthText.noChanges) }
                    ForEach(r.changes, id: \.self) { c in
                        ListRow(title: store.category(c.category)?.name ?? "No label",
                                detail: MonthText.change(c, money: money)) { EmptyView() }
                    }
                }
            }
            Card(title: "New regular charges") {
                if r.newCharges.isEmpty { Text(MonthText.noNewCharges).quiet() }
                ForEach(r.newCharges) { c in
                    ListRow(title: c.name, detail: MonthText.newCharge(c, money: money)) { EmptyView() }
                }
            }
            Card(title: "Price rises") {
                if r.priceRises.isEmpty { Text(MonthText.noPriceRises).quiet() }
                ForEach(r.priceRises) { c in
                    ListRow(title: c.name, detail: MonthText.priceRise(c, money: money)) {
                        Label("Price up", systemImage: "arrow.up.right").foregroundStyle(Theme.clay)
                    }
                }
            }
            Card(title: "Goals") {
                if r.goals.isEmpty { Text(MonthText.noGoals).quiet() }
                ForEach(Array(r.goals.enumerated()), id: \.offset) { _, g in
                    ListRow(title: g.name, detail: MonthText.goal(g, money: money)) {
                        if g.reached {
                            Label { Text("Reached") } icon: { Image(systemName: "checkmark.seal.fill").foregroundStyle(Theme.gold) }
                        }
                    }
                }
            }
        }
    }

    private func figure(_ title: String, _ cents: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).quiet()
            Amount(cents).font(Theme.figureCard)
        }
    }
}

/// A slim line that says last month's review is ready. Takes no room when there is none to announce.
struct MonthBanner: View {
    @EnvironmentObject var store: Store
    @Environment(\.monthNow) private var now
    let open: () -> Void

    var body: some View {
        if let month = store.data.reviewDue(now: now ?? .now) {
            Notice {
                Text("\(monthName(month)) in review is ready.")
                Spacer()
                Button("Open", action: open)
            }
        }
    }
}
