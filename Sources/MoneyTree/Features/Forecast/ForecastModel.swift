import MoneyCore
import SwiftUI

/// The forecast as last worked out, kept the same way as the unusual charges.
@MainActor private enum ForecastCache {
    static weak var source: Derived?
    static var day = Date.distantPast
    static var forecast: Forecast?
    static var backtest: ForecastBacktest?
}

extension Store {
    func forecast(now: Date = .now) -> (forecast: Forecast?, backtest: ForecastBacktest?) {
        let day = Calendar.current.startOfDay(for: now)
        if ForecastCache.source !== derived || ForecastCache.day != day {
            ForecastCache.source = derived
            ForecastCache.day = day
            ForecastCache.forecast = data.forecast(now: now)
            ForecastCache.backtest = data.forecastBacktest(now: now)
        }
        return (ForecastCache.forecast, ForecastCache.backtest)
    }
}

private struct ForecastPlanKey: EnvironmentKey {
    static var defaultValue: PlannedExpense? { nil }
}

extension EnvironmentValues {
    /// The planned expense the screen starts with. Set only for pictures.
    var forecastPlan: PlannedExpense? {
        get { self[ForecastPlanKey.self] }
        set { self[ForecastPlanKey.self] = newValue }
    }
}

/// The sentences of the screen. `money` writes an amount, or hides it.
enum ForecastText {
    static func day(_ d: Date) -> String { d.formatted(.dateTime.day().month(.wide)) }

    static func lowest(_ d: ForecastDay, money: (Int) -> String) -> String {
        "Lowest point: \(money(d.cents)) on \(day(d.date))."
    }

    static func planned(_ p: PlannedExpense, with: Forecast, without: Forecast, money: (Int) -> String) -> String {
        "With \(money(p.cents)) on \(day(p.date)), the lowest point is \(money(with.lowest.cents)) on \(day(with.lowest.date)), "
            + "instead of \(money(without.lowest.cents)) on \(day(without.lowest.date))."
    }

    static let estimate = "This is an estimate, not a promise."
    static let counted = "It starts from today's balance in current accounts and cash, then counts regular charges, regular income and what you usually spend on each day of the week, from up to 90 days. The shaded band shows how unsure it is."
    static let costs = "Your regular costs come off on their dates, at your part. Those not yet paid from earlier count tomorrow."
    static let notCounted = "Transfers, including card repayments and moves to savings, are not counted. Card spending is not either."
    static func newest(_ d: Date) -> String { "Newest row: \(d.formatted(.dateTime.day().month(.wide).year()))." }

    static func backtest(_ b: ForecastBacktest, money: (Int) -> String) -> [String] {
        let month = b.month.formatted(.dateTime.month(.wide))
        func gap(_ cents: Int) -> String { "\(money(abs(cents))) \(cents < 0 ? "less" : "more")" }
        let end = b.endDifference == 0 ? "At the end of \(month) you had exactly what it would have said."
            : "At the end of \(month) you had \(gap(b.endDifference)) than it would have said."
        let largest = b.largestDifference == 0 ? "No day was off."
            : "The largest daily gap was on \(day(b.largestDate)): \(gap(b.largestDifference)) than forecast."
        return [end, largest]
    }
    static let noBacktest = "Not enough history to check last month."
    static let empty = "The forecast needs four weeks of rows in a current account or cash."
}
