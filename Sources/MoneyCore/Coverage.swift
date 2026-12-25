import Foundation

// Which months the imported rows cover in full, so that a month without data is never taken for a month
// with little spending. Worked out from the rows and the last bank update. Nothing here is stored.
//
// What counts as imported: booked rows of current accounts, else of any account but cash, else any booked row.
// Pending rows and cash are typed by hand, or not final, and say nothing about how far a statement reaches.
//
// A month is covered when all of this holds:
// - the first imported row is on or before its first day,
// - it has ended,
// - it has an imported row,
// - the newest imported row is within its last 7 days or later, or the bank was updated after it ended.

struct Coverage {
    /// The day of the oldest imported row.
    let first: Date?
    /// The date of the newest one.
    let newest: Date?
    private let months: Set<Date>
    private let synced: Date?
    private let calendar: Calendar

    /// Days at the end of a month in which the newest row may fall and the month still count.
    static let endDays = 7

    init(_ data: VaultData, calendar: Calendar) {
        let booked = data.transactions.filter { !$0.isPending }
        func rows(_ keep: (AccountKind) -> Bool) -> [Transaction] {
            let ids = Set(data.accounts.filter { keep($0.kind) }.map(\.id))
            return booked.filter { ids.contains($0.accountID) }
        }
        var evidence = rows { $0 == .current }
        if evidence.isEmpty { evidence = rows { $0 != .cash } }
        if evidence.isEmpty { evidence = booked }
        self.calendar = calendar
        first = evidence.map(\.date).min().map(calendar.startOfDay(for:))
        newest = evidence.map(\.date).max()
        months = Set(evidence.compactMap { calendar.dateInterval(of: .month, for: $0.date)?.start })
        let linked = data.bank?.links.contains { $0.accountID != nil } == true
        synced = linked ? data.bank?.lastUpdate : nil
    }

    /// Whether the month has any imported row.
    func hasRows(in date: Date) -> Bool {
        calendar.dateInterval(of: .month, for: date).map { months.contains($0.start) } ?? false
    }

    /// Whether the month holding `date` is covered in full.
    func covers(_ date: Date, now: Date) -> Bool {
        guard let first, let newest, let month = calendar.dateInterval(of: .month, for: date),
              first <= month.start, month.end <= now, months.contains(month.start),
              let tail = calendar.date(byAdding: .day, value: -Self.endDays, to: month.end) else { return false }
        return newest >= tail || synced.map { $0 >= month.end } == true
    }
}
