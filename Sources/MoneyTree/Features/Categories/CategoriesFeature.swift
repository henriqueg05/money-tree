import SwiftUI

struct CategoriesFeature: Feature {
    let name = "Categories", title = "Categories", icon = "tag"
    let group = FeatureGroup.settings
    /// A section of Settings.
    let isHidden = true
    var settingsSection: SettingsSection? { SettingsSection(title: "Categories", shortcut: "9") { AnyView(CategoriesScreen()) } }
    func checks(in dir: URL, _ check: (String, Bool) -> Void) { categoriesChecks(check) }
}
