import AppKit
import MoneyCore
import MoneyUI
import SwiftUI

/// The list as last worked out. The store makes a new `derived` on every change, so that one going away,
/// or a new day, is when the list is worked out again.
@MainActor private enum UnusualCache {
    static weak var source: Derived?
    static var day = Date.distantPast
    static var list: [Unusual] = []
}

extension Store {
    func unusual(now: Date = .now) -> [Unusual] {
        let day = Calendar.current.startOfDay(for: now)
        if UnusualCache.source !== derived || UnusualCache.day != day {
            UnusualCache.source = derived
            UnusualCache.day = day
            UnusualCache.list = data.unusual(now: now)
        }
        return UnusualCache.list
    }
}

enum UnusualText {
    /// What the other lines of the card leave of its four, and never less than one.
    static func room(needs: Int, copyDue: Bool) -> Int { max(1, 4 - min(4, needs) - (copyDue ? 1 : 0)) }

    static func line(_ u: Unusual, name: String, money: (Int) -> String) -> String {
        func day(_ d: Date) -> String { d.formatted(.dateTime.day().month()) }
        switch u.kind {
        case .large(let usual):
            return "\(name) charged \(money(u.cents)) on \(day(u.date)), usually \(money(usual))."
        case .double(let first):
            let when = Calendar.current.isDate(first, inSameDayAs: u.date) ? "on \(day(u.date))" : "on \(day(first)) and \(day(u.date))"
            return "\(name) charged \(money(u.cents)) twice, \(when)."
        case .missed:
            return "\(name), \(money(u.cents)), was expected on \(day(u.date)) and has not come."
        }
    }
}

/// Lines of the "Needs you" card, each with its button.
struct UnusualNotice: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let copyDue = !store.isDemo && store.data.copyIsDue()
        let room = UnusualText.room(needs: store.derived.needsYou().count, copyDue: copyDue)
        ForEach(store.unusual().prefix(room)) { u in
            let text = UnusualText.line(u, name: store.derived.name(u.text), money: { store.money($0) })
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(text).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                Button("This is fine") { store.change { $0.acceptUnusual(u) } }
                    .buttonStyle(.link)
                    .accessibilityLabel("This is fine: \(text)")
            }
        }
    }
}

@MainActor func unusualSnapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) {
    func pictures(_ title: String, _ width: CGFloat, _ height: CGFloat) {
        for dark in [false, true] {
            shot(AnyView(RootView(screen: "Overview").environmentObject(store)),
                 title + (dark ? " dark" : ""), NSSize(width: width, height: height), dark)
        }
    }
    let cal = Calendar.current
    func ago(_ days: Int) -> Date { cal.date(byAdding: .day, value: -days, to: .now)! }
    // One line of each kind, over invented rows. `calm` clears the demo's other lines, so that all three fit.
    func open(calm: Bool) {
        store.openDemo()
        store.change { d in
            if calm {
                let other = d.categories.first { $0.name == "Shopping" }?.id
                d.transactions.removeAll { $0.isStale(now: .now) }
                for i in d.transactions.indices where d.transactions[i].categoryID == nil && !d.transactions[i].isTransfer {
                    d.transactions[i].categoryID = other
                }
                for i in d.categories.indices { d.categories[i].budgetCents = nil }
            }
            let category = d.categories.first { $0.name == "Shopping" }?.id
            func add(_ date: Date, _ text: String, _ cents: Int) {
                d.transactions.append(Transaction(accountID: d.accounts[0].id, date: date, text: text, cents: cents,
                                                  categoryID: category))
            }
            for back in [130, 90, 55] { add(ago(back), "INVENTED GARAGE", -2_000) }
            add(ago(6), "INVENTED GARAGE", -9_500)
            add(ago(3), "INVENTED BAKERY", -1_250)
            add(ago(2), "INVENTED BAKERY", -1_250)
            for back in 1...3 { add(cal.date(byAdding: .month, value: -back, to: ago(12))!, "INVENTED GYM", -2_500) }
        }
    }

    open(calm: true)
    pictures("Unusual", 1180, 900)
    pictures("Unusual narrow", 980, 900)
    store.hideAmounts = true
    pictures("Unusual hidden", 1180, 900)
    store.hideAmounts = false

    open(calm: false)
    pictures("Unusual busy", 1180, 900)
    store.openDemo()
}
