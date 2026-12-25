import Foundation
import MoneyCore

/// What the form of one regular cost holds, and the cost it makes.
struct CostDraft: Identifiable {
    let id = UUID()
    /// The cost being changed, or nil when one is added.
    var original: RegularCost?
    /// The date the form was opened with.
    var shownDate: Date
    var name = ""
    var cents: Int?
    var everyMonths = 1
    var date: Date
    var monthOnly = false
    var categoryID: UUID?
    var importance = RegularCost.Importance.essential
    var paidBy = RegularCost.Payer.me
    var myPartCents: Int?
    var alreadyPutByCents: Int?
    var matchKey: String?

    init(name: String = "", cents: Int? = nil, everyMonths: Int = 1, date: Date = .now, monthOnly: Bool = false,
         categoryID: UUID? = nil, matchKey: String? = nil) {
        self.name = name; self.cents = cents; self.everyMonths = everyMonths; self.date = date; shownDate = date
        self.monthOnly = monthOnly; self.categoryID = categoryID; self.matchKey = matchKey
    }

    init(_ cost: RegularCost, due: Date) {
        self.init(name: cost.name, cents: cost.cents, everyMonths: cost.interval, date: due, monthOnly: cost.monthOnly == true,
                  categoryID: cost.categoryID, matchKey: cost.matchKey)
        original = cost
        importance = cost.importance
        paidBy = cost.paidBy
        myPartCents = cost.myPartCents
        alreadyPutByCents = cost.alreadyPutByCents
    }

    /// A week's charge does not fit a list of months, so it goes in as its share of a month.
    init(_ s: Subscription, categoryID: UUID?) {
        let every = s.days < 40 ? 1 : s.days < 100 ? 3 : s.days < 200 ? 6 : 12
        self.init(name: s.name, cents: s.days < 10 ? (s.yearlyCents + 6) / 12 : s.cents, everyMonths: every, date: s.next,
                  categoryID: categoryID, matchKey: s.key)
    }

    init(_ s: CostSuggestion, categoryID: UUID?) {
        self.init(name: s.name, cents: s.cents, everyMonths: s.everyMonths, date: s.next, categoryID: categoryID, matchKey: s.key)
    }

    /// A subscription filled from a payment. A merchant that already has a cost shows that cost.
    static func subscription(from row: MoneyCore.Transaction, name: String, in data: VaultData,
                             now: Date = .now, calendar: Calendar = .current) -> CostDraft {
        let key = row.text.merchantKey
        guard let old = data.cost(covering: key) else {
            return CostDraft(name: name, cents: -row.cents, date: next(after: row.date, every: 1, now: now, calendar: calendar),
                             matchKey: key.isEmpty ? nil : key)
        }
        var draft = CostDraft(old, due: data.costBook(now: now, calendar: calendar).nextDue(old))
        draft.original = nil
        draft.matchKey = key
        return draft
    }

    /// The first date from today on, counted from a payment.
    static func next(after paid: Date, every months: Int, now: Date = .now, calendar: Calendar = .current) -> Date {
        let from = calendar.startOfDay(for: paid), today = calendar.startOfDay(for: now)
        var times = 1, next = from
        repeat {
            next = calendar.date(byAdding: .month, value: times * max(1, months), to: from) ?? today
            times += 1
        } while next < today
        return next
    }

    /// The cost a new subscription saves. Where its merchant already has one, that one is changed.
    func subscription(in data: VaultData, now: Date = .now, calendar: Calendar = .current) -> RegularCost {
        var draft = self
        if let old = data.cost(covering: matchKey ?? name.merchantKey) {
            let due = data.costBook(now: now, calendar: calendar).nextDue(old)
            draft = CostDraft(old, due: due)
            draft.name = name; draft.cents = cents; draft.everyMonths = everyMonths; draft.date = date
            draft.paidBy = paidBy; draft.myPartCents = myPartCents
            draft.monthOnly = draft.monthOnly && calendar.isDate(date, inSameDayAs: due)
            draft.matchKey = old.matchKey ?? matchKey
        }
        draft.categoryID = data.categories.first { $0.role == .subscriptions }?.id
        var cost = draft.cost(now: now, calendar: calendar)
        if let key = matchKey, !cost.keys.contains(key) { cost.otherKeys = (cost.otherKeys ?? []) + [key] }
        return cost
    }

    var isValid: Bool {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let cents,
              cents != 0, abs(cents) <= PlanRules.maxCents else { return false }
        return paidBy != .shared || myPartCents.map { abs($0) <= abs(cents) } == true
    }

    /// The cost to save. An unchanged date keeps the first date, so that payments stay where they were.
    /// Another day of the same month moves only the day. Anything else starts the cost's count again from today,
    /// and what should have been put by is carried over.
    func cost(now: Date = .now, calendar: Calendar = .current) -> RegularCost {
        let day = calendar.startOfDay(for: date)
        let monthOnly = monthOnly && everyMonths >= 12
        var cost = original ?? RegularCost(name: name, cents: 0, everyMonths: everyMonths, next: day, added: now)
        cost.name = name
        cost.cents = abs(cents ?? 0)
        cost.categoryID = categoryID
        cost.kind = importance.rawValue
        cost.payer = paidBy.rawValue
        cost.myPartCents = paidBy == .shared ? myPartCents.map { abs($0) } : nil
        cost.alreadyPutByCents = alreadyPutByCents.map { abs($0) }
        cost.matchKey = matchKey
        // Naming another merchant takes back the ones remembered from answers.
        if let old = original, old.matchKey != matchKey { cost.otherKeys = nil }
        cost.everyMonths = everyMonths
        cost.monthOnly = monthOnly ? true : nil
        guard let old = original else { return cost }
        let sameInterval = old.interval == everyMonths
        if sameInterval, day == calendar.startOfDay(for: shownDate), monthOnly == (old.monthOnly == true) { return cost }
        if sameInterval, calendar.isDate(day, equalTo: shownDate, toGranularity: .month) {
            var parts = calendar.dateComponents([.year, .month], from: old.next)
            let length = calendar.range(of: .day, in: .month, for: old.next)?.count ?? 28
            parts.day = min(calendar.component(.day, from: day), length)
            cost.next = calendar.date(from: parts) ?? day
            // The date already marked as paid stays paid wherever it lands in its month.
            cost.paidThrough = old.paidThrough.flatMap { calendar.dateInterval(of: .month, for: $0) }
                .flatMap { calendar.date(byAdding: .day, value: -1, to: $0.end) }
        } else {
            cost.next = day
            cost.added = now
            cost.paidThrough = nil
            if alreadyPutByCents == old.alreadyPutByCents, everyMonths > 1 {
                var data = VaultData()
                data.saveCost(old)
                let due = data.costBook(now: now, calendar: calendar).shouldBePutBy(old, asOf: now)
                if due > 0 { cost.alreadyPutByCents = min(due, cost.myCents) }
            }
        }
        return cost
    }
}

extension RegularCost {
    /// The answer "yes" to the real amount. Where only my part of a shared cost leaves the account,
    /// it is my part that changes.
    func taking(_ real: Int) -> RegularCost {
        var cost = self
        if paidBy == .shared, abs(real - myCents) < abs(real - cents) {
            cost.myPartCents = min(real, cents)
        } else {
            cost.cents = real
        }
        cost.keptCents = real
        return cost
    }

    /// Whether to offer "Mark paid": overdue, or close enough that a payment would belong to the date.
    func isDue(_ next: Date, now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard paidBy != .family else { return false }
        if monthOnly == true {
            return next <= now || calendar.isDate(next, equalTo: now, toGranularity: .month)
        }
        let limit = calendar.date(byAdding: .day, value: CostBook.window, to: calendar.startOfDay(for: now))!
        return next <= limit
    }
}
