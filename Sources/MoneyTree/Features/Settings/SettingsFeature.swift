import MoneyCore
import SwiftUI

struct SettingsFeature: Feature {
    let name = Shell.settings, title = "Settings", icon = "gearshape"
    let group = FeatureGroup.settings
    let shortcut: KeyEquivalent? = ","
    func view(go: @escaping (String) -> Void) -> AnyView { AnyView(SettingsScreen()) }
    func checks(in dir: URL, _ check: (String, Bool) -> Void) { settingsChecks(check) }

    func snapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) {
        store.openDemo()
        let usual = NSSize(width: 1180, height: 780), narrow = NSSize(width: 980, height: 640)
        func window(_ shell: Shell) -> AnyView { AnyView(RootView(shell: shell).environmentObject(store)) }
        for dark in [false, true] {
            let tail = dark ? " dark" : ""
            for (file, section) in [("categories", "Categories"), ("bank", "Bank"), ("security", "Security")] {
                shot(window(Shell(screen: section)), "Settings \(file)" + tail, usual, dark)
                shot(window(Shell(screen: section)), "Settings \(file) narrow" + tail, narrow, dark)
            }
            let hidden = Shell(screen: "Transactions")
            hidden.sidebarHidden = true
            shot(window(hidden), "Settings sidebar hidden" + tail, narrow, dark)
            // A month asked for by another screen, as the period picker shows it.
            let asked = Shell()
            asked.showTransactions(month: .now, category: .any, onlyPending: false)
            shot(window(asked), "Settings month asked" + tail, narrow, dark)
        }
    }
}
