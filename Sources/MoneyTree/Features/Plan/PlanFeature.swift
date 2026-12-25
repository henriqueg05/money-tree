import AppKit
import MoneyCore
import MoneyUI
import SwiftUI

/// The monthly plan.
struct PlanFeature: Feature {
    let name = "Plan", title = "Plan", icon = "map"
    let group = FeatureGroup.plan
    func view(go: @escaping (String) -> Void) -> AnyView { AnyView(PlanScreen(go: go)) }
    func overviewNotice(go: @escaping (String) -> Void) -> AnyView? { AnyView(PlanNotice { go(name) }) }
    func checks(in dir: URL, _ check: (String, Bool) -> Void) { planChecks(check) }
    func snapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) { planSnapshots(store, shot) }
}

/// The line on Overview, only with an income.
private struct PlanNotice: View {
    @EnvironmentObject var store: Store
    let open: () -> Void
    var body: some View {
        if !(store.data.planSettings.incomes ?? []).isEmpty {
            let plan = store.data.plan()
            if plan.incomeCents > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Left to spend this month: \(store.money(plan.month.leftCents)), \(store.money(plan.month.perDayCents)) a day until \(PlanText.day(plan.month.nextIncome)).")
                        .monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    Button("Open plan", action: open).buttonStyle(.link)
                }
            }
        }
    }
}
