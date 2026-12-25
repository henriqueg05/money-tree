import MoneyCore
import MoneyUI
import SwiftUI

struct TaxScreen: View {
    @EnvironmentObject var store: Store
    @State private var year = Calendar.current.component(.year, from: .now)
    var body: some View {
        let d = store.data
        let byID = Dictionary(uniqueKeysWithValues: d.categories.map { ($0.id, $0) })
        var totals: [TaxSector: Int] = [:]
        for t in d.transactions where !t.isTransfer && t.cents < 0 && Calendar.current.component(.year, from: t.date) == year {
            if let s = t.categoryID.flatMap({ byID[$0]?.tax }) { totals[s, default: 0] -= t.cents }
        }
        return Page(title: "IRS check") { Stepper("\(String(year))", value: $year, in: 2015...2100) } content: {
            Text("Compare these totals with e-Fatura. A sector much lower there usually means invoices without your NIF or waiting to be classified.")
                .quiet()
            Card {
                if totals.isEmpty {
                    EmptyState(title: "Nothing for this year", text: "Expenses in categories with an IRS sector appear here.")
                } else {
                    ForEach(TaxSector.allCases) { s in
                        HStack { Text(s.rawValue); Spacer(); Amount(totals[s] ?? 0).monospacedDigit() }.padding(.vertical, 4)
                        if s != TaxSector.allCases.last { Divider() }
                    }
                }
            }
            Text("This is what you spent, not what you can deduct. Only invoices with your NIF count, and each sector has its own limit.").quiet()
        }
    }
}
