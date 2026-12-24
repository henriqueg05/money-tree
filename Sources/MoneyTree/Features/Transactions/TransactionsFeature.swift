import SwiftUI

struct TransactionsFeature: Feature {
    let name = "Transactions", title = "Transactions", icon = "list.bullet.rectangle"
    let group = FeatureGroup.money
    let shortcut: KeyEquivalent? = "2"
    func view(go: @escaping (String) -> Void) -> AnyView { AnyView(TransactionsScreen()) }
    func checks(in dir: URL, _ check: (String, Bool) -> Void) { transactionsChecks(in: dir, check) }
}
