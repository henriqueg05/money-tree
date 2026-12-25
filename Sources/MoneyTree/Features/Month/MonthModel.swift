import MoneyCore
import SwiftUI

private struct MonthNowKey: EnvironmentKey {
    static var defaultValue: Date? { nil }
}

extension EnvironmentValues {
    /// The day the banner and the screen take for today. Set only for pictures.
    var monthNow: Date? {
        get { self[MonthNowKey.self] }
        set { self[MonthNowKey.self] = newValue }
    }
}

extension Store {
    /// Notes that a month's review has been shown, the first time only.
    func showReview(_ month: Date) {
        guard let stored = data.storedReviews, stored[VaultData.reviewKey(month)] == nil else { return }
        change { _ = $0.recordReview(month) }
    }
}

/// The sentences of the review, one for each case. `money` writes an amount, or hides it.
enum MonthText {
    static func totals(_ r: MonthReview, money: (Int) -> String) -> String {
        "\(money(r.income)) came in and \(money(r.spent)) went out."
    }

    static func kept(_ r: MonthReview, money: (Int) -> String) -> String {
        if r.kept > 0 { return "You kept \(money(r.kept))." }
        if r.kept < 0 { return "\(money(-r.kept)) more went out than came in." }
        return "As much went out as came in."
    }

    static func change(_ c: CategoryChange, money: (Int) -> String) -> String {
        let side = c.change > 0 ? "more" : "less"
        return "\(money(abs(c.change))) \(side) than usual: \(money(c.cents)) against \(money(c.usualCents))."
    }

    static func usual(months: Int) -> String { "Usual is the middle of \(months) earlier complete months." }
    static let noHistory = "Changes show once two earlier months are complete."
    static let partial = "This month is not fully imported, so it is not compared."
    static let noChanges = "Spending was as usual."

    static func newCharge(_ c: ReviewCharge, money: (Int) -> String) -> String { "Now charging \(money(c.cents)) each time." }
    static let noNewCharges = "No new regular charges."

    static func priceRise(_ c: ReviewCharge, money: (Int) -> String) -> String {
        "Now \(money(c.cents)), up from \(money(c.previousCents))."
    }
    static let noPriceRises = "No price rises."

    static func goal(_ g: ReviewGoal, money: (Int) -> String) -> String {
        if g.reached { return "\(money(g.savedCents)) of \(money(g.targetCents)) saved." }
        return "\(money(g.savedCents)) of \(money(g.targetCents)) saved, \(money(g.targetCents - g.savedCents)) to go."
    }
    static let noGoals = "No goals."

    static func putBy(_ cents: Int, money: (Int) -> String) -> String {
        "\(money(cents)) more was paid from money put by, so it is not counted here."
    }

    static func cost(_ c: ReviewCost, money: (Int) -> String, now: Date = .now) -> String {
        let day = c.date.formatted(.dateTime.day().month(.wide))
        let due = c.monthOnly ? "in \(c.date.formatted(.dateTime.month(.wide)))" : "on \(day)"
        switch c.state {
        case .paid: return "\(money(c.cents)) paid on \(day)."
        case .markedPaid: return "\(money(c.cents)) due \(due), marked as paid."
        case .unpaid:
            if c.date >= Calendar.current.startOfDay(for: now) { return "\(money(c.cents)) is due \(due)." }
            return "\(money(c.cents)) was due \(due). No payment found."
        }
    }
}
