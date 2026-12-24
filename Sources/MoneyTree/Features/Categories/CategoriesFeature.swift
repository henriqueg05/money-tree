import SwiftUI

struct CategoriesFeature: Feature {
    let name = "Categories", title = "Categories", icon = "tag"
    let group = FeatureGroup.settings
    let shortcut: KeyEquivalent? = "8"
    func view(go: @escaping (String) -> Void) -> AnyView { AnyView(CategoriesScreen()) }
    func checks(in dir: URL, _ check: (String, Bool) -> Void) { categoriesChecks(check) }
}
