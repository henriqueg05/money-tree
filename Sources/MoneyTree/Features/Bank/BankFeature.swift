import SwiftUI

struct BankFeature: Feature {
    let name = "Bank", title = "Bank", icon = "link"
    let group = FeatureGroup.settings
    let isHidden = true
    var settingsSection: SettingsSection? { SettingsSection(title: "Bank connection") { AnyView(BankSettings()) } }
    func checks(in dir: URL, _ check: (String, Bool) -> Void) {
        bankChecks(check)
        MainActor.assumeIsolated { bankSecretChecks(in: dir, check) }
        helperChecks(check)
    }
    func snapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) { bankSnapshots(store, shot) }
    func banner(shown: String, go: @escaping (String) -> Void) -> AnyView? {
        AnyView(BankBanner(shown: shown) { go("Accounts") })
    }
    func bankUpdate(_ store: Store) -> (() -> Void)? {
        guard store.phase == .open, !store.isDemo, !store.bankBusy, store.data.bank != nil else { return nil }
        return { Task { await store.updateBank() } }
    }
    func aroundAccounts(_ page: @escaping (AccountsAdditions) -> AnyView) -> AnyView? {
        AnyView(BankAccountsHost(page: page))
    }
}
