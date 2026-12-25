import Charts
import MoneyCore
import MoneyUI
import SwiftUI

struct ForecastScreen: View {
    @EnvironmentObject var store: Store
    @Environment(\.forecastPlan) private var plan

    var body: some View {
        let worked = store.forecast()
        Page(title: "Forecast") { EmptyView() } content: {
            if let forecast = worked.forecast {
                ForecastCards(forecast: forecast, backtest: worked.backtest, plan: plan)
            } else {
                Card { EmptyState(title: "Not enough history yet", text: ForecastText.empty) }
            }
        }
    }
}

private struct ForecastCards: View {
    @EnvironmentObject var store: Store
    let forecast: Forecast
    let backtest: ForecastBacktest?
    /// The planned expense, only while the screen is open.
    @State private var cents: Int?
    @State private var date: Date
    /// A new number empties the field.
    @State private var cleared = 0

    init(forecast: Forecast, backtest: ForecastBacktest?, plan: PlannedExpense?) {
        self.forecast = forecast
        self.backtest = backtest
        _cents = State(initialValue: plan?.cents)
        _date = State(initialValue: plan?.date ?? forecast.days[0].date)
    }

    private var planned: PlannedExpense? {
        cents.flatMap { $0 == 0 ? nil : PlannedExpense(date: date, cents: abs($0)) }
    }

    var body: some View {
        let money = { (c: Int) in store.money(c) }
        let shown = planned.map(forecast.adding) ?? forecast
        let low = shown.lowest
        VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
            Card(title: "Balance to \(ForecastText.day(forecast.days[forecast.days.count - 1].date))") {
                HStack(alignment: .firstTextBaseline, spacing: 28) {
                    figure("Today", forecast.startCents).foregroundStyle(Theme.leaf)
                    figure("Lowest point, \(ForecastText.day(low.date))", low.cents)
                        .foregroundStyle(low.cents < 0 ? Theme.clay : Theme.leaf)
                }
                ForecastChart(shown: shown, without: planned == nil ? nil : forecast)
                Text(planned == nil ? "Solid line: the estimate. Shading: how far it could be off."
                     : "Solid line: with the planned expense. Dashed line: without it.").quiet()
            }
            Card(title: "What if") {
                HStack(spacing: 18) {
                    MoneyField(title: "Planned expense (€)", cents: $cents).frame(width: 260).id(cleared)
                    DatePicker("On", selection: $date, in: forecast.days[0].date...forecast.days[forecast.days.count - 1].date,
                               displayedComponents: .date)
                        .fixedSize()
                    if cents != nil {
                        Button("Clear") { cents = nil; date = forecast.days[0].date; cleared += 1 }
                    }
                }
                if let planned {
                    Text(ForecastText.planned(planned, with: shown, without: forecast, money: money))
                        .monospacedDigit().fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Add an expense to see the line move. Nothing is saved.").quiet()
                }
            }
            Card(title: "How far off it was last month") {
                if let backtest {
                    ForEach(ForecastText.backtest(backtest, money: money), id: \.self) { line in
                        Text(line).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    }
                    Text("Worked out again from only the rows there were before that month.").quiet()
                } else {
                    Text(ForecastText.noBacktest).quiet()
                }
            }
            Card(title: "What this is based on") {
                Text(ForecastText.estimate)
                Group {
                    Text(ForecastText.counted)
                    if !store.data.regularCosts.isEmpty { Text(ForecastText.costs) }
                    Text(ForecastText.notCounted)
                    Text(ForecastText.newest(forecast.newestRow))
                }
                .quiet().fixedSize(horizontal: false, vertical: true)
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

private struct ForecastChart: View {
    @EnvironmentObject var store: Store
    let shown: Forecast
    let without: Forecast?

    var body: some View {
        let low = shown.lowest
        let dips = shown.days.contains { $0.low < 0 }
        Chart {
            ForEach(shown.days, id: \.date) { d in
                AreaMark(x: .value("Date", d.date), yStart: .value("Low", euros(d.low)), yEnd: .value("High", euros(d.high)))
                    .foregroundStyle(Theme.leaf.opacity(0.18))
            }
            if let without {
                ForEach(without.days, id: \.date) { d in
                    LineMark(x: .value("Date", d.date), y: .value("Euros", euros(d.cents)), series: .value("Line", "Without"))
                        .foregroundStyle(Theme.soft)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                }
            }
            ForEach(shown.days, id: \.date) { d in
                LineMark(x: .value("Date", d.date), y: .value("Euros", euros(d.cents)), series: .value("Line", "Estimate"))
                    .foregroundStyle(Theme.leaf)
                    .lineStyle(StrokeStyle(lineWidth: 2))
            }
            if dips {
                RuleMark(y: .value("Nothing", 0.0)).foregroundStyle(Theme.line)
            }
            PointMark(x: .value("Date", low.date), y: .value("Euros", euros(low.cents)))
                .foregroundStyle(low.cents < 0 ? Theme.clay : Theme.leaf)
                .symbolSize(60)
        }
        // Room after the last day for its date on the axis.
        .chartXScale(range: .plotDimension(endPadding: 44))
        .chartYScale(domain: .automatic(includesZero: false))
        .chartYAxis {
            if !store.amountsHidden {
                AxisMarks { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let v = value.as(Double.self) { Text(store.money(Int((v * 100).rounded()))) }
                    }
                    // The system's grey for axis labels is too faint on a card.
                    .foregroundStyle(Theme.soft)
                }
            }
        }
        .chartXAxis { AxisMarks { _ in AxisGridLine(); AxisTick(); AxisValueLabel().foregroundStyle(Theme.soft) } }
        .frame(height: 240)
        .accessibilityElement()
        .accessibilityLabel("Balance forecast")
        .accessibilityValue("Today \(store.money(shown.startCents)), at the end \(store.money(shown.days[shown.days.count - 1].cents)). "
                            + ForecastText.lowest(low, money: { store.money($0) }))
    }

    private func euros(_ cents: Int) -> Double { Double(cents) / 100 }
}
