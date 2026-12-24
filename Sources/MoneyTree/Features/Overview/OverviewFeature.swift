import SwiftUI

struct OverviewFeature: Feature {
    let name = "Overview", title = "Overview", icon = "chart.bar.xaxis"
    let group = FeatureGroup.money
    let shortcut: KeyEquivalent? = "1"
    func view(go: @escaping (String) -> Void) -> AnyView { AnyView(OverviewScreen(go: go)) }
}
