import SwiftUI

struct SubscriptionsFeature: Feature {
    let name = "Subscriptions", title = "Subscriptions", icon = "repeat"
    let group = FeatureGroup.plan
    let shortcut: KeyEquivalent? = "4"
    func view(go: @escaping (String) -> Void) -> AnyView { AnyView(SubscriptionsScreen()) }
    func checks(in dir: URL, _ check: (String, Bool) -> Void) { subscriptionsChecks(check) }
}
