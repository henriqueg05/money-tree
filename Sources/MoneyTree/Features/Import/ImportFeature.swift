import MoneyCore
import SwiftUI

struct ImportFeature: Feature {
    let name = "Import", title = "Import", icon = "square.and.arrow.down"
    let group = FeatureGroup.money
    let isHidden = true
    func checks(in dir: URL, _ check: (String, Bool) -> Void) { importChecks(check) }
    func snapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) { importSnapshots(store, shot) }
    func importSheet(file: URL?) -> AnyView? { AnyView(ImportSheet(file: file)) }
    func checkSheet(statement: Statement?, account: UUID?, fromBank: Bool) -> AnyView? {
        AnyView(CheckSheet(statement: statement, account: account, fromBank: fromBank))
    }
}
