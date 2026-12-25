import Foundation
import MoneyCore
import MoneyUI
import SwiftUI

// How the investment screens write days, units, prices and percentages, and read what is typed.

extension CalendarDay {
    /// Noon of that day here, for pickers, charts and text.
    var date: Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let p = parts
        return calendar.date(from: DateComponents(year: p.year, month: p.month, day: p.day, hour: 12)) ?? .now
    }
}

private let portuguese = Locale(identifier: "pt_PT")

func dayText(_ day: CalendarDay) -> String { day.date.formatted(.dateTime.day().month().year()) }

/// 0.01 is one percent.
func percent(_ rate: Double, sign: Bool = false, places: Int = 1) -> String {
    rate.formatted(.percent.precision(.fractionLength(places)).sign(strategy: sign ? .always(includingZero: false) : .automatic).locale(portuguese))
}

@MainActor func gainColour(_ cents: Int) -> Color { cents > 0 ? Theme.green : Theme.ink }

/// Units tell how much is owned, so they hide with the amounts.
@MainActor func unitsText(_ units: Decimal, _ store: Store) -> String {
    store.amountsHidden ? "••••" : units.formatted(.number.precision(.fractionLength(0...8)).locale(portuguese))
}

/// A price of one unit. A nil currency is left unwritten.
@MainActor func priceText(_ price: Decimal, _ currency: String?, _ store: Store) -> String {
    if store.amountsHidden { return MoneyDisplay.hiddenText }
    let number = price.formatted(.number.precision(.fractionLength(2...6)).locale(portuguese))
    guard let currency else { return number }
    return "\(number) \(currency == "EUR" ? "€" : currency)"
}

/// "1,5", "1.5" or "1.234,5". Nil for anything else.
func decimalTyped(_ text: String) -> Decimal? {
    var s = text.filter { !$0.isWhitespace }
    if s.contains(",") { s = s.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") }
    guard s.range(of: #"^([0-9]+(\.[0-9]*)?|\.[0-9]+)$"#, options: .regularExpression) != nil else { return nil }
    return Decimal(string: s, locale: Locale(identifier: "en_US_POSIX"))
}
