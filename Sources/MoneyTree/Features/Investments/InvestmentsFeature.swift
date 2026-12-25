import SwiftUI

struct InvestmentsFeature: Feature {
    let name = "Investments", title = "Investments", icon = "chart.line.uptrend.xyaxis"
    let group = FeatureGroup.wealth
    let shortcut: KeyEquivalent? = "7"
    func view(go: @escaping (String) -> Void) -> AnyView { AnyView(InvestmentsScreen()) }

    func snapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) { investmentsSnapshots(store, shot) }

    func checks(in dir: URL, _ check: (String, Bool) -> Void) {
        investmentsChecks(check)
        revolutChecks(check)
        priceChecks(check)
    }
}
