import SwiftUI

struct BudgetsFeature: Feature {
    let name = "Budgets", title = "Budgets", icon = "gauge.with.needle"
    let group = FeatureGroup.plan
    let shortcut: KeyEquivalent? = "3"
    func view(go: @escaping (String) -> Void) -> AnyView { AnyView(BudgetsScreen()) }
}
