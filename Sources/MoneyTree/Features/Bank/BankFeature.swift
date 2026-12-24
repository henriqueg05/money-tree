import SwiftUI

struct BankFeature: Feature {
    let name = "Bank", title = "Bank", icon = "link"
    let group = FeatureGroup.money
    let isHidden = true
    func checks(in dir: URL, _ check: (String, Bool) -> Void) {
        bankChecks(check)
        helperChecks(check)
    }
    func snapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) { bankSnapshots(store, shot) }
    func banner(shown: String, go: @escaping (String) -> Void) -> AnyView? {
        AnyView(BankBanner(shown: shown) { go("Accounts") })
    }
    func aroundAccounts(_ page: @escaping (AccountsAdditions) -> AnyView) -> AnyView? {
        AnyView(BankAccountsHost(page: page))
    }
}
