import SwiftUI

struct GoalsFeature: Feature {
    let name = "Goals", title = "Goals", icon = "flag"
    let group = FeatureGroup.plan
    let shortcut: KeyEquivalent? = "5"
    func view(go: @escaping (String) -> Void) -> AnyView { AnyView(GoalsScreen()) }
}
