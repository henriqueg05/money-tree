import Foundation
import MoneyCore

/// What the Overview works out before it draws. Nothing here shows anything.
enum OverviewNeeds {
    /// Where the one action of a line leads.
    enum Action: Equatable {
        case screen(String)
        case transactions(month: Date?, category: Derived.CategoryPick, onlyPending: Bool)
    }

    static func action(for need: Need, now: Date = .now) -> Action {
        switch need {
        case .unlabelled: .screen("Review")
        case .stalePending: .transactions(month: nil, category: .any, onlyPending: true)
        case .balanceMismatch, .consent: .screen("Accounts")
        case .overBudget(let id, _): .transactions(month: now, category: .one(id), onlyPending: false)
        case .priceRise: .screen("Subscriptions")
        }
    }

    /// Four lines at most, and a copy that is due takes one of them.
    static func shown(_ needs: [Need], copyDue: Bool) -> [Need] { Array(needs.prefix(copyDue ? 3 : 4)) }

    /// The month's categories: the six that cost most, and each one-result category that is not among them.
    static func whereItWent(_ spent: [UUID?: Int], results: [UUID: Int], name: (UUID) -> String)
        -> (bars: [(id: UUID?, cents: Int)], results: [(id: UUID, cents: Int)]) {
        let bars = spent.sorted {
            $0.value != $1.value ? $0.value > $1.value : ($0.key?.uuidString ?? "") < ($1.key?.uuidString ?? "")
        }.prefix(6).map { (id: $0.key, cents: $0.value) }
        let listed = Set(bars.compactMap(\.id))
        let rest = results.filter { !listed.contains($0.key) }.sorted { name($0.key) < name($1.key) }
        return (bars, rest.map { (id: $0.key, cents: $0.value) })
    }
}
