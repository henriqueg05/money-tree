import AppKit
import SwiftUI

struct QuickAddFeature: Feature {
    let name = "QuickAdd", title = "Quick add", icon = "plus.circle"
    let group = FeatureGroup.money
    let isHidden = true

    func menuBarLabel(_ store: Store) -> AnyView? { AnyView(QuickAddLabel(store: store)) }
    func menuBarContent(_ store: Store) -> AnyView? { AnyView(QuickAddMenu()) }
    func checks(in dir: URL, _ check: (String, Bool) -> Void) { quickAddChecks(in: dir, check) }

    func snapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) {
        // The switch is given from here, so that drawing never writes to the owner's settings.
        func pictures(_ title: String, _ model: QuickAddModel, showBalance: Bool) {
            for dark in [false, true] {
                let panel = QuickAddPanel(model: model, showBalance: .constant(showBalance))
                shot(onPaper(panel, store), title + (dark ? " dark" : ""), NSSize(width: 300, height: 260), dark)
            }
        }
        store.openDemo()
        pictures("Quick add hidden", QuickAddModel(), showBalance: false)
        let model = QuickAddModel()
        model.type("4,50 cafe", store)
        model.submit(store)
        pictures("Quick add balance", model, showBalance: true)
        store.lock()
        pictures("Quick add locked", model, showBalance: true)
        store.openDemo()
    }
}
