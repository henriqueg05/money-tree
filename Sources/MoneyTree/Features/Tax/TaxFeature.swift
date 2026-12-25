import SwiftUI

struct TaxFeature: Feature {
    let name = "Tax", title = "IRS check", icon = "doc.text"
    let group = FeatureGroup.wealth
    let shortcut: KeyEquivalent? = "8"
    func view(go: @escaping (String) -> Void) -> AnyView { AnyView(TaxScreen()) }
}
