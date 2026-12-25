import AppKit
import MoneyCore
import SwiftUI

struct ForecastFeature: Feature {
    let name = "Forecast", title = "Forecast", icon = "calendar"
    let group = FeatureGroup.plan

    func view(go: @escaping (String) -> Void) -> AnyView { AnyView(ForecastScreen()) }
    func checks(in dir: URL, _ check: (String, Bool) -> Void) {
        unusualChecks(check)
        forecastChecks(check)
    }
    func snapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) {
        unusualSnapshots(store, shot)
        forecastSnapshots(store, shot)
    }
    func overviewNotice(go: @escaping (String) -> Void) -> AnyView? { AnyView(UnusualNotice()) }
    func hasNeeds(_ store: Store) -> Bool { !store.unusual().isEmpty }
}

@MainActor private func forecastSnapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) {
    func pictures(_ title: String, _ width: CGFloat, _ height: CGFloat, plan: PlannedExpense? = nil) {
        for dark in [false, true] {
            shot(AnyView(RootView(screen: "Forecast").environmentObject(store).environment(\.forecastPlan, plan)),
                 title + (dark ? " dark" : ""), NSSize(width: width, height: height), dark)
        }
    }
    let soon = Calendar.current.date(byAdding: .day, value: 12, to: .now)!

    store.openDemo()
    pictures("Forecast full", 1180, 1100)
    pictures("Forecast narrow", 980, 1100)
    pictures("Forecast what if", 1180, 1100, plan: PlannedExpense(date: soon, cents: 45_000))
    pictures("Forecast below zero", 980, 1100, plan: PlannedExpense(date: soon, cents: 500_000))
    store.hideAmounts = true
    pictures("Forecast hidden", 1180, 1100, plan: PlannedExpense(date: soon, cents: 45_000))
    store.hideAmounts = false

    store.change { d in d.transactions = [] }
    pictures("Forecast empty", 980, 640)
    store.openDemo()
}
