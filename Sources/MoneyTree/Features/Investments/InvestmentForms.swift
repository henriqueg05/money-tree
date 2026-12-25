import MarketShared
import MoneyCore
import MoneyUI
import SwiftUI

struct AddHoldingForm: View {
    @EnvironmentObject var store: Store
    let added: (UUID) -> Void
    @State private var name = ""
    @State private var isin = ""

    var body: some View {
        EditSheet(title: "Add a holding", ok: !name.trimmingCharacters(in: .whitespaces).isEmpty) {
            TextField("Name", text: $name)
            TextField("ISIN, if it has one", text: $isin)
            Text("Add the purchases and the price or symbol next.").quiet()
        } save: {
            let code = isin.filter { !$0.isWhitespace }.uppercased()
            var id: UUID?
            store.change { id = $0.addHolding(name: name, isin: code.isEmpty ? nil : code) }
            if let id { added(id) }
        }
    }
}

struct RenameHoldingForm: View {
    @EnvironmentObject var store: Store
    let id: UUID
    @State var name: String

    var body: some View {
        EditSheet(title: "Rename", ok: !name.trimmingCharacters(in: .whitespaces).isEmpty) {
            TextField("Name", text: $name)
        } save: {
            store.change { $0.renameHolding(id, to: name) }
        }
    }
}

enum HoldingEntryKind: String, Identifiable {
    case purchase, sale, dividend, fee, split, price
    var id: String { rawValue }

    var title: String {
        switch self {
        case .purchase: "Add a purchase"
        case .sale: "Add a sale"
        case .dividend: "Add a dividend"
        case .fee: "Add a fee"
        case .split: "Add a split"
        case .price: "Type a price"
        }
    }
}

/// One dated thing about a holding.
struct HoldingEntryForm: View {
    @EnvironmentObject var store: Store
    let id: UUID
    let kind: HoldingEntryKind
    @State private var date = Date.now
    @State private var euros: Int?
    @State private var fees: Int?
    /// Units, a price or a ratio, as typed.
    @State private var number = ""

    private var day: CalendarDay { CalendarDay(date) }
    private var typed: Decimal? { decimalTyped(number) }
    private var blank: Bool { number.allSatisfy(\.isWhitespace) }

    /// The change that Save makes. False when it is refused or something is missing.
    private func apply(_ d: inout VaultData) -> Bool {
        let cents = euros ?? -1, cost = fees ?? 0
        switch kind {
        case .purchase:
            guard cents > 0, cost >= 0, blank || typed != nil else { return false }
            return d.addPurchase(id, day: day, euroCents: cents, feesCents: cost, units: typed) != nil
        case .sale:
            guard cents >= 0, cost >= 0, let units = typed else { return false }
            return d.addSale(id, day: day, euroCents: cents, units: units, feesCents: cost) != nil
        case .dividend: return d.addDividend(id, day: day, euroCents: cents) != nil
        case .fee: return d.addInvestmentFee(id, day: day, euroCents: cents) != nil
        case .split: return typed.map { d.addSplit(id, day: day, ratio: $0) } ?? false
        case .price: return typed.map { d.typePrice($0, of: id, day: day) } ?? false
        }
    }

    var body: some View {
        var trial = store.data
        let ok = apply(&trial)
        return EditSheet(title: kind.title, ok: ok) {
            DatePicker("Day", selection: $date, in: ...Date.now, displayedComponents: .date)
            switch kind {
            case .purchase:
                MoneyField(title: "Euros paid, fees included (€)", cents: $euros)
                MoneyField(title: "Of which fees (€)", cents: $fees)
                numberField("Exact units, if you know them")
                if blank, let cents = euros, cents > 0 { proposal(cents) }
            case .sale:
                MoneyField(title: "Euros received, after fees (€)", cents: $euros)
                MoneyField(title: "Fees (€)", cents: $fees)
                numberField("Units sold")
                if !ok, typed != nil, euros != nil { Text("You did not hold that many units on that day.").foregroundStyle(Theme.clay) }
            case .dividend: MoneyField(title: "Euros received (€)", cents: $euros)
            case .fee: MoneyField(title: "Fee (€)", cents: $euros)
            case .split:
                numberField("New units for each old one")
                if !ok, typed != nil { Text("That ratio would leave a sale of more than you held.").foregroundStyle(Theme.clay) }
            case .price:
                let currency = store.derived.investing().records[id]?.currency ?? "EUR"
                numberField("Price of one unit (\(currency))")
            }
        } save: {
            store.change { _ = apply(&$0) }
        }
    }

    private func numberField(_ title: String) -> some View {
        TextField(title, text: $number).opacity(store.covered ? 0 : 1)
    }

    private func proposal(_ cents: Int) -> some View {
        Group {
            if let units = store.data.proposedUnits(id, day: day, euroCents: cents, feesCents: fees ?? 0) {
                Text("About \(unitsText(units, store)) units from that day's price, marked estimated.").quiet()
            } else {
                Text("There is no price for that day, so type the units.").foregroundStyle(Theme.clay)
            }
        }
    }
}

// MARK: Symbols

struct MatchRow: View {
    let match: MarketMatch
    let choose: (MarketMatch) -> Void

    var body: some View {
        ListRow(title: match.name,
                detail: ["\(match.code).\(match.exchange)", match.currency, match.isin].compactMap { $0 }.joined(separator: " · ")) {
            Button("Choose") { choose(match) }
        }
    }
}

/// Finding a symbol by search, or typing it.
struct SymbolSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let title: String
    let choose: (MarketMatch) -> Void
    @State private var text = ""
    @State private var found: [MarketMatch] = []
    @State private var message: String?
    @State private var searching = false
    @State private var symbol = ""
    @State private var currency = "EUR"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title2.weight(.semibold))
            if store.hasPriceKey {
                HStack {
                    TextField("Name, code or ISIN", text: $text, prompt: Text("Name, code or ISIN"))
                        .textFieldStyle(.roundedBorder).labelsHidden().onSubmit { search() }
                        .accessibilityLabel("Name, code or ISIN")
                    Button("Search") { search() }.disabled(searching || text.allSatisfy(\.isWhitespace))
                }
                Text("A search uses one of today's requests.").quiet()
                if searching { ProgressView().controlSize(.small) }
                if let message { Text(message).foregroundStyle(Theme.clay).fixedSize(horizontal: false, vertical: true) }
                if !found.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(found.enumerated()), id: \.offset) { m in
                                MatchRow(match: m.element) { choose($0); dismiss() }
                            }
                        }
                    }
                    .frame(height: 200)
                }
                Divider()
            } else {
                Text("Searching needs a price key, under Get prices.").quiet()
            }
            Text("Or type the symbol as EODHD writes it, code and exchange, such as VWCE.XETRA.").quiet()
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Symbol", text: $symbol, prompt: Text("Symbol"))
                    .textFieldStyle(.roundedBorder).labelsHidden().accessibilityLabel("Symbol")
                TextField("Currency", text: $currency, prompt: Text("Currency"))
                    .textFieldStyle(.roundedBorder).labelsHidden().frame(width: 70).accessibilityLabel("Currency")
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Use this symbol") { useTyped() }.disabled(typedMatch == nil)
            }
        }
        .padding(22).frame(width: 460)
        .background(Theme.paper)
    }

    private var typedMatch: MarketMatch? {
        let written = symbol.trimmingCharacters(in: .whitespaces).uppercased()
        let money = currency.trimmingCharacters(in: .whitespaces).uppercased()
        guard let dot = written.lastIndex(of: "."), dot != written.startIndex, written.index(after: dot) != written.endIndex,
              !written.contains(" "), money.count == 3, money.allSatisfy(\.isLetter) else { return nil }
        return MarketMatch(code: String(written[..<dot]), exchange: String(written[written.index(after: dot)...]),
                           name: written, type: "", country: "", currency: money)
    }

    private func useTyped() {
        guard let match = typedMatch else { return }
        choose(match)
        dismiss()
    }

    private func search() {
        let wanted = text
        searching = true
        message = nil
        Task {
            let result = await store.searchPrices(wanted)
            searching = false
            switch result {
            case .success(let matches):
                found = matches
                if matches.isEmpty { message = "Nothing was found." }
            case .failure(let failure):
                found = []
                message = failure.message
            }
        }
    }
}

/// The one index fund to compare with.
struct CompareFundSheet: View {
    @EnvironmentObject var store: Store

    var body: some View {
        SymbolSheet(title: "Index fund to compare with") { match in
            store.change { $0.setCompareFund("\(match.code).\(match.exchange)", currency: match.currency) }
        }
    }
}
