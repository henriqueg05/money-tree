import Foundation
import MoneyCore

/// The words of the plan screen, and which step of the saving order is now.
enum PlanText {
    enum Step: Int { case debt = 1, fund, goals, invest }

    /// The first step that still has something to do.
    static func current(_ plan: PlanSummary) -> Step {
        if plan.order.openDebtCents > 0 { return .debt }
        if plan.fund.targetCents == 0 || plan.fund.savedCents < plan.fund.targetCents { return .fund }
        return plan.order.goals.isEmpty ? .invest : .goals
    }

    static func kind(_ kind: PlanIncome.Kind) -> String { kind.rawValue.capitalized }

    static func day(_ date: Date) -> String { date.formatted(.dateTime.day().month(.wide)) }

    static func date(_ month: PlanMonth) -> Date {
        Calendar.current.date(from: DateComponents(year: month.year, month: month.month, day: 1))!
    }

    static func tenths(_ value: Int) -> String { "\(value / 10).\(value % 10)" }

    /// Which complete months usual spending comes from, and how old the newest row is.
    static func months(_ usual: PlanUsual, now: Date = .now, calendar: Calendar = .current) -> String {
        let year = calendar.component(.year, from: now)
        let names = usual.months.map { m in
            monthNames[m.month - 1] + (m.year == year ? "" : " \(m.year)")
        }
        let list = names.count > 1 ? names.dropLast().joined(separator: ", ") + " and " + names.last! : names.first ?? ""
        var text = switch names.count {
        case 0: "There is no complete month of transactions yet, so what you usually spend is not known."
        case 1: "Usual spending comes from only 1 complete month: \(list)."
        case 2: "Usual spending is the middle of only 2 complete months: \(list)."
        default: "Usual spending is the middle of \(list)."
        }
        if let newest = usual.newestRow {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: newest),
                                               to: calendar.startOfDay(for: now)).day ?? 0
            text += days <= 0 ? " The newest row is from today." : " The newest row is \(days) \(days == 1 ? "day" : "days") old."
        }
        return text
    }

    /// Said while a payment waits for the owner's yes or no. Nil when none does.
    static func countedTwice(_ waiting: [CostQuestion]) -> String? {
        var names: [String] = []
        for q in waiting where !names.contains(q.costName) { names.append(q.costName) }
        guard let last = names.last else { return nil }
        let list = names.count > 1 ? names.dropLast().joined(separator: ", ") + " and " + last : last
        return "\(list) may be counted twice until you answer under Needs you on Overview."
    }

    private static let monthNames = ["January", "February", "March", "April", "May", "June", "July", "August",
                                     "September", "October", "November", "December"]
}
