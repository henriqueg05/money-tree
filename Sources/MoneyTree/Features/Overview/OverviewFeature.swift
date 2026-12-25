import AppKit
import MoneyCore
import SwiftUI

struct OverviewFeature: Feature {
    let name = "Overview", title = "Overview", icon = "chart.bar.xaxis"
    let group = FeatureGroup.money
    let shortcut: KeyEquivalent? = "1"
    func view(go: @escaping (String) -> Void) -> AnyView { AnyView(OverviewScreen(go: go)) }
    func checks(in dir: URL, _ check: (String, Bool) -> Void) { overviewChecks(check) }

    func snapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) {
        func pictures(_ title: String, _ width: CGFloat, _ height: CGFloat) {
            for dark in [false, true] {
                shot(AnyView(RootView(screen: name).environmentObject(store)), title + (dark ? " dark" : ""),
                     NSSize(width: width, height: height), dark)
            }
        }
        // 980 wide is the smallest window, with 767 for the screen.
        pictures("Overview narrow", 980, 640)
        pictures("Overview full", 1180, 1650)
        pictures("Overview full narrow", 980, 1800)

        store.hideAmounts = true
        pictures("Overview hidden", 980, 1800)
        store.hideAmounts = false

        // A month of this year in which more went out than came in, also with Increase Contrast.
        store.change { d in
            guard let earlier = Calendar.current.date(byAdding: .month, value: -2, to: .now) else { return }
            d.transactions.append(Transaction(accountID: d.accounts[0].id, date: earlier, text: "INVENTED REPAIR", cents: -90_000))
        }
        pictures("Overview year ring", 980, 1800)
        for dark in [false, true] {
            shot(AnyView(RootView(screen: name).environmentObject(store).environment(\.forceIncreaseContrast, true)),
                 "Overview year ring contrast" + (dark ? " dark" : ""), NSSize(width: 980, height: 1800), dark)
        }
        store.openDemo()

        // A bank that differs and a consent about to end, and a one-result category that won.
        store.change { d in
            let account = d.accounts[0]
            d.bank = BankState(links: [BankLink(key: "invented", name: account.name, accountID: account.id,
                                                bankCents: d.bookedBalance(account) - 1_250)],
                               consentEnds: Calendar.current.date(byAdding: .day, value: 3, to: .now))
            d.transactions.removeAll { $0.categoryID == nil || $0.isStale() }
            if let casino = d.categories.first(where: { $0.name == "Casino" }) {
                d.transactions.append(Transaction(accountID: account.id, date: .now, text: "INVENTED CASINO", cents: 4_200, categoryID: casino.id))
            }
        }
        pictures("Overview bank", 980, 1800)
        store.openDemo()

        // Nothing to look at.
        store.change { d in
            d.transactions.removeAll { $0.categoryID == nil || $0.isStale() || $0.text == "SPOTIFY" }
            for i in d.categories.indices { d.categories[i].budgetCents = nil }
        }
        pictures("Overview calm", 980, 640)
        store.openDemo()

        // Only this month, so there is no history to draw.
        store.change { d in d.transactions.removeAll { !Calendar.current.isDate($0.date, equalTo: .now, toGranularity: .month) } }
        pictures("Overview new", 980, 1800)
        store.openDemo()

        store.change { d in d.accounts = []; d.transactions = [] }
        pictures("Overview empty", 980, 640)
        store.openDemo()

        flowPictures(store, shot)
    }

    /// The money map, as wide as the smallest window leaves it.
    private func flowPictures(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) {
        func pictures(_ title: String, _ height: CGFloat, _ screen: OverviewScreen, contrast: Bool = false) {
            for dark in [false, true] {
                shot(onPaper(screen.environment(\.forceIncreaseContrast, contrast), store), title + (dark ? " dark" : ""),
                     NSSize(width: 767, height: height), dark)
            }
        }
        pictures("Overview flow month", 820, OverviewScreen(shown: .flow))
        pictures("Overview flow smaller", 1000, OverviewScreen(shown: .flow, band: .smallerUses))
        pictures("Overview flow year", 1100, OverviewScreen(shown: .flow, span: .year, band: .kept))
        pictures("Overview flow contrast", 820, OverviewScreen(shown: .flow), contrast: true)

        store.hideAmounts = true
        pictures("Overview flow hidden", 820, OverviewScreen(shown: .flow))
        store.hideAmounts = false

        // More went out than came in.
        store.change { d in
            d.transactions.removeAll { $0.cents > 0 && Calendar.current.isDate($0.date, equalTo: .now, toGranularity: .month) }
            d.transactions.append(Transaction(accountID: d.accounts[0].id, date: .now, text: "INVENTED REFUND", cents: 4_100))
        }
        pictures("Overview flow overspent", 820, OverviewScreen(shown: .flow))
        store.openDemo()
    }
}
