import Charts
import MarketShared
import MoneyCore
import MoneyUI
import SwiftUI

/// Everything about one holding.
struct HoldingDetail: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let id: UUID
    var height: CGFloat = 680
    @State private var form: HoldingEntryKind?
    @State private var renaming = false
    @State private var searching = false
    @State private var deleting = false
    @State private var found: [MarketMatch] = []
    @State private var lookupMessage: String?
    @State private var exactFor: UUID?
    @State private var exact = ""
    @State private var problem: String?

    var body: some View {
        if let h = store.data.holdings.first(where: { $0.id == id }) {
            let investing = store.derived.investing()
            let record = investing.records[id] ?? HoldingRecord()
            let position = investing.summary.positions.first { $0.id == id }
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(h.name).font(Theme.sheetTitle)
                    Button("Rename") { renaming = true }.buttonStyle(.link)
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                .padding([.horizontal, .top], 22).padding(.bottom, 12)
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                        if let position { figures(position) }
                        price(h, record, position)
                        identity(h, record)
                        entries(record)
                        Button("Delete this holding", role: .destructive) { deleting = true }
                    }
                    .padding(.horizontal, 22).padding(.bottom, 22)
                }
            }
            .frame(width: 660, height: height)
            .background(Theme.paper)
            .sheet(item: $form) { HoldingEntryForm(id: id, kind: $0).showsMoney(store) }
            .sheet(isPresented: $renaming) { RenameHoldingForm(id: id, name: h.name) }
            .sheet(isPresented: $searching) { SymbolSheet(title: "Symbol of \(h.name)") { choose($0) } }
            .confirmDelete("Delete this holding with its purchases and prices?", isPresented: $deleting) {
                store.change { $0.removeHolding(id) }
                dismiss()
            }
            .task { await lookUp(h) }
        }
    }

    private func figures(_ p: InvestmentPosition) -> some View {
        Card {
            HStack(alignment: .top, spacing: 30) {
                figure("Value") { Amount(p.valueCents) }
                figure("Cost of what is held") { Amount(p.costCents) }
                figure("Gain on it") { Amount(p.openGainCents, sign: true).foregroundStyle(gainColour(p.openGainCents)) }
                figure("Units") { Text(unitsText(p.units, store)) }
                Spacer(minLength: 0)
            }
            if p.realisedCents != 0 || p.dividendCents != 0 {
                Text("Sales less fees \(store.money(p.realisedCents, sign: true)) · Dividends \(store.money(p.dividendCents, sign: true))").quiet()
            }
        }
    }

    private func figure(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).quiet()
            content().font(Theme.figureRow)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Price

    private func price(_ h: Holding, _ record: HoldingRecord, _ position: InvestmentPosition?) -> some View {
        let history = store.data.priceHistory(id)
        let today = CalendarDay(.now)
        return Card(title: "Price of one unit") {
            if let p = position?.price {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(priceText(p.price, p.currency, store)).font(Theme.figureCard)
                    Text("on \(dayText(p.day)), \(p.source.rawValue)").quiet()
                    if p.isOld(today: today) { Text("Old").foregroundStyle(Theme.clay) }
                }
                chart(history, record, today)
            } else {
                Text("No price yet. Type one, or choose a symbol below and refresh prices.").quiet()
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Type a price") { form = .price }
                Spacer()
            }
            ForEach(record.typed.keys.sorted(by: >).prefix(5), id: \.self) { key in
                if let day = CalendarDay(key), let value = record.typed[key].flatMap({ Decimal(string: $0) }) {
                    HStack {
                        Text("Typed for \(dayText(day))").quiet()
                        Spacer()
                        Text(priceText(value, record.currency ?? "EUR", store)).monospacedDigit()
                        Button("Remove") { store.change { $0.typePrice(nil, of: id, day: day) } }.buttonStyle(.link)
                    }
                }
            }
        }
    }

    @ViewBuilder private func chart(_ history: [PricePoint], _ record: HoldingRecord, _ today: CalendarDay) -> some View {
        if !history.isEmpty {
            let bought = record.purchases.compactMap { t in
                t.day.flatMap { day in history.last { $0.day <= day }.map { (id: t.id, day: day, price: $0.price) } }
            }
            VStack(alignment: .leading, spacing: 6) {
                Chart {
                    ForEach(steps(history, today), id: \.day) { p in
                        LineMark(x: .value("Day", p.day.date), y: .value("Price", NSDecimalNumber(decimal: p.price).doubleValue))
                            .interpolationMethod(.stepEnd).foregroundStyle(Theme.leaf)
                    }
                    ForEach(bought, id: \.id) { b in
                        PointMark(x: .value("Day", b.day.date), y: .value("Price", NSDecimalNumber(decimal: b.price).doubleValue))
                            .foregroundStyle(Theme.ink).symbolSize(45)
                            .accessibilityLabel("Purchase on \(dayText(b.day))")
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartXAxis { AxisMarks { _ in AxisGridLine(); AxisTick(); AxisValueLabel().foregroundStyle(Theme.soft) } }
                .chartYAxis {
                    if !store.amountsHidden { AxisMarks { _ in AxisGridLine(); AxisValueLabel().foregroundStyle(Theme.soft) } }
                }
                .accessibilityHidden(store.amountsHidden)
                .frame(height: 160)
                Text("Dots are your purchases.").font(.caption).quiet()
            }
        }
    }

    /// The prices, with the last one holding until today.
    private func steps(_ history: [PricePoint], _ today: CalendarDay) -> [(day: CalendarDay, price: Decimal)] {
        var line = history.map { (day: $0.day, price: $0.price) }
        if let last = history.last, last.day < today { line.append((today, last.price)) }
        return line
    }

    // MARK: Symbol

    private func identity(_ h: Holding, _ record: HoldingRecord) -> some View {
        Card(title: "Where prices come from") {
            if let symbol = record.symbol {
                Text([symbol, record.exchange, record.currency ?? "EUR", record.isin.map { "ISIN \($0)" }]
                    .compactMap { $0 }.joined(separator: " · "))
                    .textSelection(.enabled)
            } else {
                Text(record.isin.map { "ISIN \($0). No symbol chosen." } ?? "No symbol chosen, so you type the prices.").quiet()
            }
            if let lookupMessage { Text(lookupMessage).foregroundStyle(Theme.clay).fixedSize(horizontal: false, vertical: true) }
            ForEach(Array(found.enumerated()), id: \.offset) { MatchRow(match: $0.element, choose: choose) }
            HStack {
                Button(record.symbol == nil ? "Choose a symbol" : "Change the symbol") { searching = true }
                if record.symbol != nil {
                    Button("Remove the symbol") {
                        store.change { $0.setHoldingIdentity(id, symbol: nil, exchange: nil, currency: record.currency, isin: record.isin) }
                    }
                }
                Spacer()
            }
        }
    }

    /// A fund known only by its ISIN is searched for once.
    private func lookUp(_ h: Holding) async {
        let record = store.data.holdingRecord(h)
        guard !store.isDemo, store.hasPriceKey, record.symbol == nil, !(record.isin ?? "").isEmpty,
              !store.data.isinWasTried(id) else { return }
        switch await store.lookUpISIN(h) {
        case .success(let matches): found = matches
        case .failure(let failure): lookupMessage = failure.message
        }
    }

    private func choose(_ match: MarketMatch) {
        let record = store.data.holdingRecord(store.data.holdings.first { $0.id == id }!)
        store.change {
            $0.setHoldingIdentity(id, symbol: "\(match.code).\(match.exchange)", exchange: match.exchange,
                                  currency: match.currency, isin: match.isin ?? record.isin)
        }
        found = []; lookupMessage = nil
    }

    // MARK: Entries

    private struct Entry: Identifiable {
        let id: UUID
        let day: CalendarDay?
        let title: String
        var units: Decimal?
        var estimated = false
        let cents: Int
    }

    private func list(_ r: HoldingRecord) -> [Entry] {
        let all = r.purchases.map { Entry(id: $0.id, day: $0.day, title: "Bought", units: $0.units, estimated: $0.estimated, cents: $0.euroCents) }
            + r.sales.map { Entry(id: $0.id, day: $0.day, title: "Sold", units: $0.units, estimated: $0.estimated, cents: $0.euroCents) }
            + r.dividends.map { Entry(id: $0.id, day: $0.day, title: "Dividend", cents: $0.euroCents) }
            + r.fees.map { Entry(id: $0.id, day: $0.day, title: "Fee", cents: $0.euroCents) }
        return all.sorted { ($0.day?.number ?? .min) > ($1.day?.number ?? .min) }
    }

    private func entries(_ record: HoldingRecord) -> some View {
        let all = list(record)
        return Card(title: "Purchases, sales, dividends and fees") {
            HStack {
                Button("Add a purchase") { form = .purchase }
                Button("Sale") { form = .sale }.accessibilityLabel("Add a sale")
                Button("Dividend") { form = .dividend }.accessibilityLabel("Add a dividend")
                Button("Fee") { form = .fee }.accessibilityLabel("Add a fee")
                Button("Split") { form = .split }.accessibilityLabel("Add a split")
                Spacer()
            }
            if let problem { Text(problem).foregroundStyle(Theme.clay).fixedSize(horizontal: false, vertical: true) }
            if all.isEmpty { Text("Nothing bought yet.").quiet() }
            ForEach(all) { e in
                row(e)
                if e.id != all.last?.id { Divider() }
            }
            ForEach(record.splits.sorted { $0.day > $1.day }, id: \.day) { s in
                Text("Split on \(dayText(s.day)): \(s.ratio.formatted()) units for each one").quiet()
            }
        }
    }

    private func row(_ e: Entry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(e.title).font(.body.weight(.medium))
                        if let day = e.day { Text(dayText(day)).quiet() }
                        else { Text("date missing").foregroundStyle(Theme.clay) }
                    }
                    if let units = e.units {
                        Text("\(unitsText(units, store)) units\(e.estimated ? " · estimated" : "")").quiet()
                    }
                }
                Spacer()
                if e.estimated {
                    Button("Exact units") { exactFor = e.id; exact = "" }.buttonStyle(.link)
                }
                Amount(e.cents).monospacedDigit()
                Button { remove(e.id) } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless).accessibilityLabel("Delete \(e.title)")
            }
            if exactFor == e.id {
                HStack {
                    TextField("Exact units", text: $exact, prompt: Text("Units from your broker"))
                        .textFieldStyle(.roundedBorder).labelsHidden().frame(width: 200)
                        .accessibilityLabel("Exact units")
                    Button("Set") { setUnits(e.id) }.disabled((decimalTyped(exact) ?? 0) <= 0)
                    Button("Cancel") { exactFor = nil }
                }
            }
        }
        .padding(.vertical, Theme.rowInset)
    }

    private func setUnits(_ trade: UUID) {
        guard let units = decimalTyped(exact) else { return }
        var done = false
        store.change { done = $0.setUnits(units, trade: trade, of: id) }
        problem = done ? nil : "Those units would leave a sale of more than you held."
        if done { exactFor = nil }
    }

    private func remove(_ entry: UUID) {
        var done = false
        store.change { done = $0.removeInvestmentEntry(entry, of: id) }
        problem = done ? nil : "A later sale needs this purchase. Delete the sale first."
    }
}
