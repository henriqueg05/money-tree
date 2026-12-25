import Charts
import MoneyCore
import MoneyUI
import SwiftUI

/// A holding picked to be looked at.
private struct Picked: Identifiable { let id: UUID }

struct InvestmentsScreen: View {
    @EnvironmentObject var store: Store
    @State private var range = InvestmentRange.year
    @State private var picked: Picked?
    @State private var adding = false
    @State private var connecting = false
    @State private var importing = false
    @State private var choosingFund = false

    var body: some View {
        let investing = store.derived.investing()
        let holdings = store.data.holdings
        Page(title: "Investments") {
            if store.hasPriceKey {
                Button(store.isRefreshing ? "Refreshing…" : "Refresh prices") { store.refreshPrices() }.disabled(store.isRefreshing)
                Button("Price key") { connecting = true }
            } else {
                Button("Get prices") { connecting = true }
            }
            Button("Import from Revolut") { importing = true }
            Button("Add a holding") { adding = true }.buttonStyle(.borderedProminent)
        } content: {
            if store.hasPriceKey {
                VStack(alignment: .leading, spacing: 4) {
                    if let message = store.priceMessage { Text(message).foregroundStyle(Theme.clay) }
                    Text("\(store.data.priceCallsLeft()) price requests left today.").quiet()
                }
            }
            ForEach(investing.book.questions, id: \.symbol) { SplitQuestionCard(question: $0) }
            if holdings.isEmpty {
                Card {
                    EmptyState(title: "No holdings yet",
                               text: "Add funds, shares, crypto, Certificados de Aforro or a PPR, or import a Revolut statement. You can type every price yourself, so no price service learns what you own.")
                }
            } else {
                summaryCard(investing.summary)
                Card(title: "Value and money put in") { chart(investing) }
                compareCard(investing)
                list(investing)
            }
        }
        .sheet(item: $picked) { HoldingDetail(id: $0.id).showsMoney(store) }
        .sheet(isPresented: $adding) { AddHoldingForm { picked = Picked(id: $0) } }
        .sheet(isPresented: $connecting) { PricesConnectSheet() }
        .sheet(isPresented: $importing) { RevolutSheet().showsMoney(store) }
        .sheet(isPresented: $choosingFund) { CompareFundSheet() }
    }

    // MARK: Summary

    private func summaryCard(_ s: InvestmentSummary) -> some View {
        // The cost of what is still held.
        let putIn = s.valueCents - s.openGainCents
        let sold = store.derived.investing().records.values.contains { !$0.sales.isEmpty }
        return Card {
            Text(sold ? "What you still hold cost you \(store.money(putIn)) and it is worth \(store.money(s.valueCents))."
                      : "You put in \(store.money(putIn)) and it is worth \(store.money(s.valueCents)).")
                .font(Theme.figureStat).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 36) {
                stat("Value today") { Amount(s.valueCents).font(Theme.figureTotal) }
                stat("Since yesterday") {
                    if let change = s.changeCents {
                        Amount(change, sign: true).font(Theme.figureCard).foregroundStyle(gainColour(change))
                        if let rate = s.changeRate { Text(percent(rate, sign: true, places: 2)).quiet() }
                    } else {
                        Text("No price for yesterday").quiet()
                    }
                }
                stat("Gained in all") {
                    Amount(s.gainedCents, sign: true).font(Theme.figureCard).foregroundStyle(gainColour(s.gainedCents))
                    Text("Still held \(store.money(s.openGainCents, sign: true))").quiet()
                    Text("Sales less fees \(store.money(s.realisedCents, sign: true))").quiet()
                    Text("Dividends \(store.money(s.dividendCents, sign: true))").quiet()
                }
                stat("Yearly return") {
                    if let rate = s.yearlyRate {
                        Text(percent(rate, sign: true)).font(Theme.figureCard).foregroundStyle(rate >= 0 ? Theme.green : Theme.ink)
                    } else {
                        Text("Needs 90 days, with every purchase dated.").quiet()
                            .frame(maxWidth: 190, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func stat(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            content()
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Chart

    @ViewBuilder private func chart(_ investing: Derived.Investing) -> some View {
        let points = store.derived.investmentHistory(range)
        let compared = points.contains { $0.compareCents != nil }
        Picker("Period", selection: $range) {
            Text("1 month").tag(InvestmentRange.month)
            Text("3 months").tag(InvestmentRange.quarter)
            Text("12 months").tag(InvestmentRange.year)
            Text("All").tag(InvestmentRange.all)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        if points.count < 2 {
            EmptyState(title: "No line yet", text: "It starts once a holding has a purchase and a price.")
        } else {
            Chart {
                ForEach(points, id: \.day) { p in
                    line(p.day, p.valueCents, "Value", Theme.leaf, [])
                    line(p.day, p.putInCents, "Put in", Theme.soft, [6, 4])
                    if let c = p.compareCents { line(p.day, c, "Compared fund", Theme.ink, [2, 3]) }
                }
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis { AxisMarks { _ in AxisGridLine(); AxisTick(); AxisValueLabel().foregroundStyle(Theme.soft) } }
            .chartYAxis {
                if !store.amountsHidden { AxisMarks { _ in AxisGridLine(); AxisValueLabel().foregroundStyle(Theme.soft) } }
            }
            .chartLegend(.hidden)
            .accessibilityHidden(store.amountsHidden)
            .frame(height: 220)
            HStack(spacing: 18) {
                key("Value", Theme.leaf, [])
                key("Put in", Theme.soft, [6, 4])
                if compared, let symbol = investing.book.compareSymbol { key("Same money in \(symbol)", Theme.ink, [2, 3]) }
            }
        }
    }

    private func line(_ day: CalendarDay, _ cents: Int, _ name: String, _ colour: Color, _ dash: [CGFloat]) -> some ChartContent {
        LineMark(x: .value("Day", day.date), y: .value("Euros", Double(cents) / 100), series: .value("Line", name))
            .interpolationMethod(.stepEnd)
            .foregroundStyle(colour)
            .lineStyle(StrokeStyle(lineWidth: 2, dash: dash))
    }

    private func key(_ name: String, _ colour: Color, _ dash: [CGFloat]) -> some View {
        HStack(spacing: 6) {
            Path { p in p.move(to: CGPoint(x: 0, y: 1)); p.addLine(to: CGPoint(x: 22, y: 1)) }
                .stroke(colour, style: StrokeStyle(lineWidth: 2, dash: dash))
                .frame(width: 22, height: 2)
            Text(name).font(.caption).quiet()
        }
    }

    // MARK: Compare

    private func compareCard(_ investing: Derived.Investing) -> some View {
        Card(title: "Compare with") {
            HStack(alignment: .firstTextBaseline) {
                Group {
                    if let symbol = investing.book.compareSymbol {
                        if let cents = investing.compareCents {
                            Text("The same money on the same days in \(symbol) would be worth \(store.money(cents)). Yours is worth \(store.money(investing.summary.valueCents)).")
                        } else if investing.records.values.contains(where: { $0.purchases.contains { $0.day == nil } }) {
                            Text("A purchase has no date, so \(symbol) cannot be compared.")
                        } else {
                            Text("\(symbol) has no prices reaching back to your first purchase yet.")
                        }
                    } else {
                        Text("Choose one index fund to see what the same money on the same days would be worth in it.").quiet()
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if investing.book.compareSymbol != nil {
                    Button("Change") { choosingFund = true }
                    Button("Remove") { store.change { $0.setCompareFund(nil) } }
                } else {
                    Button("Choose a fund") { choosingFund = true }
                }
            }
        }
    }

    // MARK: List

    private func list(_ investing: Derived.Investing) -> some View {
        Card(title: "Holdings") {
            ForEach(store.data.holdings) { h in
                if let p = investing.summary.positions.first(where: { $0.id == h.id }) {
                    ListRow(title: h.name, detail: detail(p, investing.records[h.id]), action: { picked = Picked(id: h.id) }) {
                        VStack(alignment: .trailing, spacing: 4) {
                            Text("\(percent(p.share)) of all").quiet().monospacedDigit()
                            ProgressLine(fraction: p.share).frame(width: 90).accessibilityHidden(true)
                        }
                        Amount(p.openGainCents, sign: true).monospacedDigit().foregroundStyle(gainColour(p.openGainCents))
                            .frame(minWidth: 110, alignment: .trailing)
                        Amount(p.valueCents).monospacedDigit().frame(minWidth: 120, alignment: .trailing)
                    }
                    if h.id != store.data.holdings.last?.id { Divider() }
                }
            }
        }
    }

    private func detail(_ p: InvestmentPosition, _ record: HoldingRecord?) -> String {
        var parts: [String] = []
        if let symbol = record?.symbol { parts.append(symbol) }
        if let price = p.price {
            parts.append("price of \(dayText(price.day)), \(price.source.rawValue)\(price.isOld(today: CalendarDay(.now)) ? ", old" : "")")
        } else {
            parts.append("no price yet")
        }
        if p.estimated { parts.append("units estimated") }
        if p.dateMissing { parts.append("date missing") }
        return parts.joined(separator: " · ")
    }
}

/// A jump in price that the app will not take without asking.
struct SplitQuestionCard: View {
    @EnvironmentObject var store: Store
    let question: SplitQuestion
    @State private var ratio = ""
    @State private var refused = false

    var body: some View {
        Card {
            Text("Was this a split?").font(.headline).foregroundStyle(Theme.clay).accessibilityAddTraits(.isHeader)
            Text("\(question.symbol) went from \(priceText(question.before, nil, store)) to \(priceText(question.after, nil, store)) on \(dayText(question.day)). Its newer prices wait for your answer.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("New units for each old one", text: $ratio, prompt: Text("2"))
                    .textFieldStyle(.roundedBorder).frame(width: 70).labelsHidden()
                    .accessibilityLabel("New units for each old one")
                Text("new units for each old one").quiet()
                Button("Yes, a split") {
                    if let r = decimalTyped(ratio) { answer(.split(r)) }
                }
                .disabled((decimalTyped(ratio) ?? 0) <= 0)
                Button("No, the price really moved") { answer(.realMove) }
            }
            if refused { Text("That ratio would leave a sale of more than you held.").foregroundStyle(Theme.clay) }
        }
    }

    private func answer(_ a: SplitAnswer) {
        var done = false
        store.change { done = $0.answerSplitQuestion(symbol: question.symbol, day: question.day, a) }
        refused = !done
    }
}
