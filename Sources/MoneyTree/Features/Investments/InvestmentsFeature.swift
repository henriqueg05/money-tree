import SwiftUI

struct InvestmentsFeature: Feature {
    let name = "Investments", title = "Investments", icon = "chart.line.uptrend.xyaxis"
    let group = FeatureGroup.wealth
    let shortcut: KeyEquivalent? = "6"
    func view(go: @escaping (String) -> Void) -> AnyView { AnyView(InvestmentsScreen()) }
}
