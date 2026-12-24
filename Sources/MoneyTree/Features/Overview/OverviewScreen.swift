import Charts
import MoneyCore
import MoneyUI
import SwiftUI

struct OverviewScreen: View {
    @EnvironmentObject var store: Store
    @State private var month = Date.now
    var go: (String) -> Void = { _ in }

    private var months: [Date] {
        (0..<6).reversed().compactMap { Calendar.current.date(byAdding: .month, value: -$0, to: month) }
    }

    var body: some View {
        let d = store.data
        let totals = store.derived.month(month)
        let income = totals.income, spent = totals.spent
        Page(title: "Overview") { MonthPicker(month: $month) } content: {
            if d.accounts.isEmpty {
                Card(title: "Start with one account") {
                    Text("Add your Montepio account, then import a statement. The rest of the app fills itself in from there.")
                        .quiet()
                    Button("Add an account") { go("Accounts") }.buttonStyle(.borderedProminent)
                }
            } else {
                ForEach(Features.all, id: \.name) { $0.overviewNotice(go: go) }
                HStack(alignment: .center, spacing: 20) {
                    VStack(alignment: .leading, spacing: 22) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Net worth today").quiet()
                            Amount(store.derived.netWorthCents).font(Theme.figureHero).foregroundStyle(Theme.ink)
                        }
                        HStack(spacing: 34) {
                            stat("In", income, Theme.leaf)
                            stat("Out", spent, Theme.ink)
                            stat("Kept", income - spent, income >= spent ? Theme.leaf : Theme.clay)
                        }
                    }
                    Spacer(minLength: 0)
                    Button { go("Goals") } label: { GoalTree(goals: d.goals, labels: true).frame(width: 520, height: 200).contentShape(Rectangle()) }
                        .buttonStyle(.plain).help("Open goals")
                }

                HStack(alignment: .top, spacing: 18) {
                    Card(title: "Six months, in and out") {
                        Chart(months, id: \.self) { m in
                            let label = m.formatted(.dateTime.month(.abbreviated))
                            BarMark(x: .value("Month", label), y: .value("Euros", Double(store.derived.month(m).income) / 100))
                                .foregroundStyle(by: .value("Flow", "In")).position(by: .value("Flow", "In"))
                            BarMark(x: .value("Month", label), y: .value("Euros", Double(store.derived.month(m).spent) / 100))
                                .foregroundStyle(by: .value("Flow", "Out")).position(by: .value("Flow", "Out"))
                        }
                        .chartForegroundStyleScale(["In": Theme.green, "Out": Theme.bark])
                        .chartYAxis(store.amountsHidden ? .hidden : .automatic)
                        .accessibilityHidden(store.amountsHidden)
                        .frame(minHeight: 210)
                    }
                    Card(title: "Where it went") { TopCategories(month: month) }.frame(width: 340)
                }.fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 18) {
                    Card(title: "Next charges") {
                        let subs = store.derived.charges().list
                        if subs.isEmpty { Text("Nothing regular found yet. It takes three charges to spot one.").quiet() }
                        ForEach(subs.prefix(4)) { s in
                            HStack {
                                Text(s.name)
                                Spacer()
                                Text(s.next.formatted(.dateTime.day().month())).quiet()
                                Amount(s.cents).monospacedDigit().frame(width: 90, alignment: .trailing)
                            }
                        }
                        if !subs.isEmpty {
                            Divider()
                            HStack {
                                Text("Left after 30 days of regular charges").quiet()
                                Spacer()
                                let left = store.derived.charges().left
                                Amount(left).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(left < 0 ? Theme.clay : Theme.leaf)
                            }
                        }
                    }
                    Card(title: "Accounts") {
                        ForEach(d.accounts) { a in
                            HStack(alignment: .firstTextBaseline) { Text(a.name); Spacer(); Balances(account: a) }
                        }
                        if !d.holdings.isEmpty {
                            HStack { Text("Investments"); Spacer(); Amount(d.investedCents).monospacedDigit() }
                        }
                    }
                }.fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func stat(_ label: String, _ cents: Int, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).quiet()
            Amount(cents).font(Theme.figureStat).foregroundStyle(color)
        }
    }
}

struct TopCategories: View {
    @EnvironmentObject var store: Store
    let month: Date
    var body: some View {
        let rows = store.derived.month(month).byCategory.sorted { $0.value > $1.value }
        let top = Double(rows.first?.value ?? 1)
        if rows.isEmpty { Text("No spending this month.").quiet() }
        ForEach(rows.prefix(6), id: \.key) { id, cents in
            VStack(spacing: 5) {
                HStack {
                    Text(store.category(id)?.name ?? "No category")
                    Spacer()
                    Amount(cents).monospacedDigit()
                }
                ProgressLine(fraction: Double(cents) / top)
            }
        }
    }
}
