import SwiftUI

struct AccountsFeature: Feature {
    let name = "Accounts", title = "Accounts", icon = "building.columns"
    let group = FeatureGroup.money
    let shortcut: KeyEquivalent? = "3"
    func view(go: @escaping (String) -> Void) -> AnyView { AnyView(AccountsScreen()) }
}
