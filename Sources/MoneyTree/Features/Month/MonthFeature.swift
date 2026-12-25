import AppKit
import MoneyCore
import SwiftUI

/// Midday of a day in the month that many months before this one.
private func day(_ monthsBack: Int, _ day: Int) -> Date {
    let cal = Calendar.current
    let start = cal.dateInterval(of: .month, for: .now)!.start
    let month = cal.date(byAdding: .month, value: -monthsBack, to: start)!
    return cal.date(byAdding: DateComponents(day: day - 1, hour: 12), to: month)!
}

struct MonthFeature: Feature {
    let name = "Month", title = "Month", icon = "calendar.badge.checkmark"
    let group = FeatureGroup.money
    func view(go: @escaping (String) -> Void) -> AnyView { AnyView(MonthScreen()) }
    func checks(in dir: URL, _ check: (String, Bool) -> Void) { monthChecks(check) }

    func banner(shown: String, go: @escaping (String) -> Void) -> AnyView? {
        shown == "Overview" ? AnyView(MonthBanner { go(name) }) : nil
    }

    func snapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) {
        func pictures(_ title: String, _ width: CGFloat, _ height: CGFloat, screen: String = "Month", now: Date? = nil) {
            for dark in [false, true] {
                shot(AnyView(RootView(screen: screen).environmentObject(store).environment(\.monthNow, now)),
                     title + (dark ? " dark" : ""), NSSize(width: width, height: height), dark)
            }
        }
        let cal = Calendar.current
        // A new regular charge, a price rise and a large bill last month, and an earlier review already shown.
        func openWithHistory() {
            store.openDemo()
            store.change { d in
                func add(_ back: Int, _ text: String, _ cents: Int, _ category: String) {
                    d.transactions.append(Transaction(accountID: d.accounts[0].id, date: day(back, 5), text: text, cents: cents,
                                                      categoryID: d.categories.first { $0.name == category }?.id))
                }
                for back in 1...3 { add(back, "INVENTED GYM", -2_500, "Leisure") }
                for back in 1...4 { add(back, "INVENTED CLOUD", back == 1 ? -799 : -699, "Subscriptions") }
                add(1, "INVENTED REPAIR", -45_000, "Car and rides")
                _ = d.recordReview(day(3, 1))
                // The repair was put by for, and one cost has no payment.
                d.saveCost(RegularCost(name: "Invented repair", cents: 45_000, everyMonths: 12, next: day(1, 5),
                                       matchKey: "INVENTED REPAIR", added: day(10, 1)))
                d.saveCost(RegularCost(name: "Invented lessons", cents: 4_000, everyMonths: 1, next: day(1, 20), added: day(1, 1)))
            }
        }

        openWithHistory()
        pictures("Month review", 1180, 1250)
        pictures("Month review narrow", 980, 1300)
        store.hideAmounts = true
        pictures("Month review hidden", 980, 1300)
        store.hideAmounts = false

        // Before the empty state: an earlier picture's screen that empties and fills again counts as shown anew.
        openWithHistory()
        pictures("Month banner", 980, 640, screen: "Overview", now: day(0, 3))

        // Only last month, and no goals: every "nothing to report" sentence.
        store.openDemo()
        store.change { d in
            d.transactions.removeAll { !cal.isDate($0.date, equalTo: day(1, 1), toGranularity: .month) }
            d.goals = []
        }
        pictures("Month first", 980, 900)

        store.openDemo()
        store.change { d in d.transactions = [] }
        pictures("Month empty", 980, 640)
        store.openDemo()
    }
}
