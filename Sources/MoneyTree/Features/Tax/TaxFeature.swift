import SwiftUI

struct TaxFeature: Feature {
    let name = "Tax", title = "IRS check", icon = "doc.text"
    let group = FeatureGroup.wealth
    let shortcut: KeyEquivalent? = "9"
    func view(go: @escaping (String) -> Void) -> AnyView { AnyView(TaxScreen()) }
}
