import Foundation
import MoneyCore

extension MoneyCore.Transaction {
    /// Booked by hand: the pending version is remembered, as an import would, so that the old statement adds nothing.
    /// Call before the date, amount or text change.
    mutating func setPending(_ on: Bool) {
        if isPending && !on { wasPending = sameRowKey }
        pending = on ? true : nil
    }
}

extension Store {
    func setCategory(_ ids: Set<UUID>, _ category: UUID?, always: Bool) {
        change { $0.assign(ids, to: category, always: always) }
    }

    func renameMerchant(of text: String, to name: String) {
        change { _ = $0.renameMerchant(of: text, to: name) }
    }

    /// Changes one row. Nothing happens, and no undo step is made, when it is gone, as after locking.
    private func changeRow(_ id: UUID, _ edit: (inout MoneyCore.Transaction) -> Void) {
        guard phase == .open, var row = transaction(id) else { return }
        let was = row
        edit(&row)
        guard row != was else { return }
        change { $0.transactions.upsert(row) }
    }

    func setPending(_ id: UUID, _ on: Bool) { changeRow(id) { $0.setPending(on) } }
    func setTransfer(_ id: UUID, _ on: Bool) { changeRow(id) { $0.isTransfer = on } }
    func setNote(_ id: UUID, _ note: String) { changeRow(id) { $0.note = note.hidingLongNumbers } }
}

enum TransactionPeriod: String, CaseIterable, Identifiable {
    case all = "All time", thisMonth = "This month", lastMonth = "Last month"
    case lastThreeMonths = "Last 3 months", thisYear = "This year", lastYear = "Last year"
    var id: String { rawValue }

    /// Whole calendar months and years. The last 3 months are this one and the two before it.
    func dates(now: Date = .now, calendar: Calendar = .current) -> Range<Date>? {
        let month = calendar.dateInterval(of: .month, for: now)!, year = calendar.dateInterval(of: .year, for: now)!
        func back(_ part: Calendar.Component, _ count: Int, _ from: Date) -> Date {
            calendar.date(byAdding: part, value: -count, to: from)!
        }
        switch self {
        case .all: return nil
        case .thisMonth: return month.start..<month.end
        case .lastMonth: return back(.month, 1, month.start)..<month.start
        case .lastThreeMonths: return back(.month, 2, month.start)..<month.end
        case .thisYear: return year.start..<year.end
        case .lastYear: return back(.year, 1, year.start)..<year.start
        }
    }
}

/// What the row of filters and the search hold, as typed.
struct TransactionFilters: Equatable {
    var period = TransactionPeriod.all
    var account: UUID?
    var category = Derived.CategoryPick.any
    var onlyPending = false
    var from = "", to = ""
    var search = ""
    /// Any moment of one calendar month. Takes the place of the period.
    var month: Date?

    var isOn: Bool { self != TransactionFilters() }

    func query(now: Date = .now) -> Derived.Query {
        let asked = month.flatMap { Calendar.current.dateInterval(of: .month, for: $0) }.map { $0.start..<$0.end }
        return Derived.Query(account: account, category: category, onlyPending: onlyPending, search: search.folded,
                             dates: asked ?? period.dates(now: now),
                             atLeast: Money.parse(from).map { abs($0) }, atMost: Money.parse(to).map { abs($0) })
    }
}

extension TransactionFilters {
    /// What another screen asked for, and nothing else.
    init(_ request: TransactionsRequest) {
        self.init(category: request.category, onlyPending: request.onlyPending, month: request.month)
    }
}
