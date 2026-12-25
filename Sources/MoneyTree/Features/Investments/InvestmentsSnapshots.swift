import AppKit
import MoneyCore
import SwiftUI

/// The investments of the demo: the whole screen, one holding, and the sheets.
@MainActor func investmentsSnapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) {
    func pictures(_ title: String, _ width: CGFloat, _ height: CGFloat, _ view: () -> AnyView) {
        for dark in [false, true] { shot(view(), title + (dark ? " dark" : ""), NSSize(width: width, height: height), dark) }
    }
    func screen() -> AnyView { AnyView(RootView(screen: "Investments").environmentObject(store)) }

    store.openDemo()
    pictures("Investments full", 1180, 1400, screen)
    store.hideAmounts = true
    pictures("Investments hidden", 1180, 1400, screen)
    pictures("Investments detail hidden", 660, 1300) {
        onPaper(HoldingDetail(id: store.data.holdings[0].id, height: 1300), store)
    }
    store.hideAmounts = false
    pictures("Investments detail", 660, 1300) { onPaper(HoldingDetail(id: store.data.holdings[0].id, height: 1300), store) }
    pictures("Investments detail typed", 660, 1300) { onPaper(HoldingDetail(id: store.data.holdings[2].id, height: 1300), store) }
    pictures("Investments prices", 460, 340) { onPaper(PricesConnectSheet(), store) }
    pictures("Investments purchase", 460, 400) { onPaper(HoldingEntryForm(id: store.data.holdings[0].id, kind: .purchase), store) }
    pictures("Investments symbol", 460, 300) { onPaper(CompareFundSheet(), store) }

    let csv = """
    Date,Ticker,Type,Quantity,Price per share,Total Amount,Currency,FX Rate
    2026-03-02T10:00:00Z,,CASH TOP-UP,,,EUR 200.00,EUR,1.0000
    2026-03-03T10:00:00Z,ZETA,BUY - MARKET,2,USD 25.00,USD 50.00,USD,1.2500
    2026-04-03T10:00:00Z,ZETA,DIVIDEND,,,USD 1.25,USD,1.2500
    2026-05-04T10:00:00Z,OMEGA,BUY - MARKET,0.5,EUR 80.00,EUR 40.00,EUR,1.0000
    2026-06-04T10:00:00Z,ZETA,SELL - MARKET,1,USD 30.00,USD 30.00,USD,1.2500
    2026-07-01T10:00:00Z,ZETA,CUSTODY CHANGE,,,USD 0.00,USD,1.2500
    someday,OMEGA,BUY - MARKET,1,EUR 80.00,EUR 80.00,EUR,1.0000
    """
    if let statement = RevolutStatement(Data(csv.utf8)) {
        pictures("Investments Revolut", 640, 460) { onPaper(RevolutSheet(statement: statement), store) }
    }

    // A jump in the newest price, to show the question.
    let fund = store.derived.investing().records[store.data.holdings[0].id]?.symbol ?? ""
    if let last = store.data.priceHistory(store.data.holdings[0].id).last {
        store.change { d in
            d.applyPrices(.closes([DayClose(day: last.day, close: last.price / 2)]), for: fund)
        }
        pictures("Investments question", 1180, 780, screen)
    }

    store.openDemo()
    store.change { d in
        for h in d.holdings { d.removeHolding(h.id) }
    }
    pictures("Investments empty", 1180, 780, screen)
    store.openDemo()
}
