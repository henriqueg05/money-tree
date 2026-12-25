import SwiftUI

struct SecurityFeature: Feature {
    let name = "Security", title = "Security", icon = "lock.shield"
    let group = FeatureGroup.settings
    /// A section of Settings.
    let isHidden = true
    var settingsSection: SettingsSection? { SettingsSection(title: "Security and data", shortcut: "0") { AnyView(SecurityScreen()) } }
    func overviewNotice(go: @escaping (String) -> Void) -> AnyView? { AnyView(CopyNotice { go(name) }) }
    func checks(in dir: URL, _ check: (String, Bool) -> Void) {
        keyChecks(in: dir.appendingPathComponent("keys"), check)
        privacyChecks(in: dir.appendingPathComponent("privacy"), check)
    }
    func snapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) { securitySnapshots(store, shot) }
}

/// The line on Overview, only when a copy is due.
private struct CopyNotice: View {
    @EnvironmentObject var store: Store
    let open: () -> Void
    var body: some View {
        if !store.isDemo && store.data.copyIsDue() { CopyDueLine(lastCopy: store.data.lastCopy, open: open) }
    }
}
