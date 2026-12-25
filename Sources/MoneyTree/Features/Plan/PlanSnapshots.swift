import AppKit
import MoneyCore
import SwiftUI

/// The demo as it opens has essentials above its allowance. A second income shows the plan with room.
@MainActor func planSnapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) {
    func pictures(_ title: String, _ width: CGFloat, _ height: CGFloat, _ view: () -> AnyView) {
        for dark in [false, true] { shot(view(), title + (dark ? " dark" : ""), NSSize(width: width, height: height), dark) }
    }
    func screen() -> AnyView { AnyView(RootView(screen: "Plan").environmentObject(store)) }

    store.openDemo()
    pictures("Plan above", 980, 3900, screen)

    store.change { d in
        d.savePlanIncome(PlanIncome(name: "Part-time pay", kind: .salary, cents: 78_000, day: 1, extraPays: true,
                                    matchText: "ordenado part-time"))
        d.savePlanIncome(PlanIncome(name: "Invented lessons", kind: .irregular, cents: 6_000, day: 10, matchText: "invented lesson"))
        d.savePlanDebt(PlanDebt(name: "Invented card", owedCents: 6_000, monthlyCents: 2_000, highInterest: true))
        d.setPlanFund(account: d.accounts[1].id)
        d.saveCost(RegularCost(name: "Invented insurance", cents: 24_000, everyMonths: 12,
                               next: Calendar.current.date(byAdding: .month, value: 5, to: .now)!, monthOnly: true))
    }
    pictures("Plan full", 1180, 4400, screen)
    store.hideAmounts = true
    pictures("Plan hidden", 980, 4500, screen)
    store.hideAmounts = false

    store.change { d in d.setPlanInvest(2_000, reason: "Invented: a gift meant for later") }
    pictures("Plan own amount", 980, 4500, screen)
    pictures("Plan income form", 460, 560) {
        onPaper(PlanIncomeForm(income: PlanIncome(name: "Part-time pay", kind: .salary, cents: 78_000, day: 1)), store)
    }

    store.openDemo()
    store.change { d in
        for income in d.planSettings.incomes ?? [] { d.removePlanIncome(income.id) }
    }
    pictures("Plan empty", 980, 640, screen)
    store.openDemo()
}
