import Foundation

// Regular costs: the list the owner keeps of what has to be paid again and again, what to set
// aside for it, and which movements paid it. Nothing about payments is stored: it is read from the rows.

private let regularSection = "regularCosts"

public struct RegularCost: Codable, Identifiable, Hashable, Sendable {
    public enum Importance: String, Sendable, CaseIterable { case essential, optional }
    public enum Payer: String, Sendable, CaseIterable { case me, family, shared }
    public static let intervals = [1, 2, 3, 6, 12]

    public var id: UUID
    public var name: String
    /// The whole charge, whoever pays it.
    public var cents: Int
    public var everyMonths: Int
    /// The first date owed. Later ones are counted from it, so a day 31 does not drift.
    public var next: Date
    /// Only the month of `next` is known.
    public var monthOnly: Bool?
    public var categoryID: UUID?
    /// Stored as text, so that a value from a later version does not make the section unreadable.
    public var kind: String
    public var payer: String
    public var myPartCents: Int?
    /// The merchant key of its movements.
    public var matchKey: String?
    public var added: Date
    public var alreadyPutByCents: Int?
    public var paidThrough: Date?
    /// A real amount the owner was asked about and did not take.
    public var keptCents: Int?
    /// Other merchants that take this cost, as the owner said when asked.
    public var otherKeys: [String]?
    /// When the owner said it was cancelled. Nothing is owed on or after this day.
    public var cancelledDate: Date?
    public var paidUntil: Date?
    /// The last charge after cancelling that the owner accepted.
    public var acceptedThrough: Date?
    /// Dates that passed while it was cancelled, before he took it back.
    public var skipped: [SkippedDates]?

    /// From `from` up to but not including `to`.
    public struct SkippedDates: Codable, Hashable, Sendable {
        public var from: Date
        public var to: Date
    }

    /// Cancelled, and the day has come.
    public func isEnded(now: Date = .now, calendar: Calendar = .current) -> Bool {
        cancelledDate.map { calendar.startOfDay(for: $0) <= calendar.startOfDay(for: now) } ?? false
    }

    public init(id: UUID = UUID(), name: String, cents: Int, everyMonths: Int, next: Date, monthOnly: Bool = false,
                categoryID: UUID? = nil, importance: Importance = .essential, paidBy: Payer = .me, myPartCents: Int? = nil,
                matchKey: String? = nil, added: Date = .now, alreadyPutByCents: Int? = nil) {
        self.id = id; self.name = name; self.cents = cents; self.everyMonths = everyMonths; self.next = next
        self.monthOnly = monthOnly ? true : nil; self.categoryID = categoryID
        kind = importance.rawValue; payer = paidBy.rawValue; self.myPartCents = myPartCents
        self.matchKey = matchKey; self.added = added; self.alreadyPutByCents = alreadyPutByCents
    }

    public var importance: Importance { Importance(rawValue: kind) ?? .essential }
    public var paidBy: Payer { Payer(rawValue: payer) ?? .me }
    public var interval: Int { max(1, everyMonths) }
    public var isAnnual: Bool { interval >= 12 }
    public var key: String { matchKey.flatMap { $0.isEmpty ? nil : $0 } ?? name.merchantKey }
    /// Every merchant whose payments can pay it.
    public var keys: [String] { [key] + (otherKeys ?? []) }
    /// What of one charge is the owner's.
    public var myCents: Int {
        switch paidBy {
        case .me: cents
        case .family: 0
        case .shared: min(max(0, myPartCents ?? cents), cents)
        }
    }
    /// My part spread evenly over the months, to the nearest cent.
    public var myMonthlyCents: Int { (myCents + interval / 2) / interval }
    public var familyMonthlyCents: Int { (cents - myCents + interval / 2) / interval }
}

private struct StoredCosts: Codable {
    var costs: [RegularCost]?
    var dismissed: [String]?
    /// Payments the owner said were of a cost.
    var confirmed: [CostLink]?
    /// Payments he said were not.
    var refused: [CostRefusal]?
    // Subscriptions, by merchant key.
    /// The interval he chose, in months.
    var subscriptionMonths: [String: Int]?
    /// When he said a charge that stopped coming is still active.
    var stillActive: [String: Date]?
    var cancellations: [String: SubscriptionCancellation]?
    /// Merchants marked "Not regular" that had no payment labelled Subscriptions then.
    var ignoredUnlabelled: [String]?
}

public struct SubscriptionCancellation: Codable, Hashable, Sendable {
    public var cancelledDate: Date
    public var paidUntil: Date?
    /// The last charge after cancelling that the owner accepted.
    public var acceptedThrough: Date?
}

/// A charge that came after the owner said it was cancelled.
public struct LateCharge: Identifiable, Hashable, Sendable {
    /// Nil for a subscription, which is known by its merchant.
    public let costID: UUID?
    public let key: String
    public let name: String
    public let cents: Int
    public let date: Date
    public var id: String { costID?.uuidString ?? "subscription:" + key }
}

/// What the owner said about subscriptions.
struct SubscriptionMarks {
    var months: [String: Int]
    var stillActive: [String: Date]
    var cancellations: [String: SubscriptionCancellation]
    var ignoredUnlabelled: [String]
}

/// A payment tied to one date of a cost by the owner's answer.
struct CostLink: Codable, Hashable {
    var movementID: UUID
    var costID: UUID
    var due: Date
}

private struct CostRefusal: Codable, Hashable {
    var movementID: UUID
    var costID: UUID
    /// Set for a merchant that is not the cost's, which is then not asked about again for it.
    var merchant: String?
}

/// "Is this the payment for that cost?": a payment that looks like it and was not matched.
public struct CostQuestion: Hashable, Sendable {
    public enum Reason: Sendable { case amount, day, merchant }
    public let movementID: UUID
    public let costID: UUID
    public let costName: String
    public let due: Date
    public let date: Date
    /// The bank's text of the payment.
    public let text: String
    /// What left the account.
    public let cents: Int
    public let reason: Reason
}

/// A row of the one list: a cost the owner keeps, or a subscription no cost covers.
public enum RegularItem: Identifiable {
    case cost(RegularCost), subscription(Subscription)
    public var id: String {
        switch self {
        case .cost(let c): c.id.uuidString
        case .subscription(let s): "subscription:" + s.key
        }
    }
    public var name: String {
        switch self {
        case .cost(let c): c.name
        case .subscription(let s): s.name
        }
    }
    /// The Annual group; everything else is in Monthly.
    public var isAnnual: Bool {
        switch self {
        case .cost(let c): c.isAnnual
        case .subscription(let s): s.days >= 300
        }
    }
    /// What it adds to the total: nothing once it has stopped or been cancelled.
    public func myMonthlyCents(now: Date = .now, calendar: Calendar = .current) -> Int {
        switch self {
        case .cost(let c): c.isEnded(now: now, calendar: calendar) ? 0 : c.myMonthlyCents
        case .subscription(let s): s.active ? (s.yearlyCents + 6) / 12 : 0
        }
    }
    /// When the owner said it was cancelled.
    public var cancelled: Date? {
        switch self {
        case .cost(let c): c.cancelledDate
        case .subscription(let s): s.cancelled
        }
    }
}

/// A cost the rows seem to show. It counts for nothing until the owner adds it.
public struct CostSuggestion: Identifiable, Hashable, Sendable {
    public var id: String { key }
    public let key: String
    public let name: String
    public let cents: Int
    public let everyMonths: Int
    public let next: Date
}

public struct CostMatch: Hashable, Sendable {
    public let movementID: UUID
    public let costID: UUID
    public let due: Date
    public let date: Date
    /// What left the account.
    public let cents: Int
    /// My share of it that had been put by.
    public let coveredCents: Int
    /// My share of it that counts as spending of its month.
    public let spendingCents: Int
}

public struct CostDue: Hashable, Sendable {
    public let costID: UUID
    public let date: Date
    public let myCents: Int
    public let monthOnly: Bool
}

public extension VaultData {
    private var storedCosts: StoredCosts { (try? sections.value(StoredCosts.self, for: regularSection)) ?? StoredCosts() }
    var regularCosts: [RegularCost] { storedCosts.costs ?? [] }
    var dismissedCosts: [String] { storedCosts.dismissed ?? [] }
    internal var costLinks: [CostLink] { storedCosts.confirmed ?? [] }

    /// False, and nothing changes, when the stored section cannot be read.
    private mutating func changeCosts(_ change: (inout StoredCosts) -> Bool) -> Bool {
        do {
            var stored = try sections.value(StoredCosts.self, for: regularSection) ?? StoredCosts()
            guard change(&stored) else { return false }
            try sections.set(stored, for: regularSection)
            return true
        } catch {
            return false
        }
    }

    /// Adds the cost, or replaces the one with its id. False without a name, an amount or a known interval.
    @discardableResult
    mutating func saveCost(_ cost: RegularCost) -> Bool {
        var cost = cost
        cost.name = cost.name.trimmingCharacters(in: .whitespacesAndNewlines)
        cost.myPartCents = cost.paidBy == .shared ? cost.myCents : nil
        guard !cost.name.isEmpty, cost.cents > 0, cost.cents <= PlanRules.maxCents,
              RegularCost.intervals.contains(cost.everyMonths) else { return false }
        return changeCosts { stored in
            var list = stored.costs ?? []
            if let i = list.firstIndex(where: { $0.id == cost.id }) { list[i] = cost } else { list.append(cost) }
            stored.costs = list
            return true
        }
    }

    @discardableResult
    mutating func removeCost(_ id: UUID) -> Bool {
        changeCosts {
            $0.costs?.removeAll { $0.id == id }
            $0.confirmed?.removeAll { $0.costID == id }
            $0.refused?.removeAll { $0.costID == id }
            return true
        }
    }

    /// The owner's answer. Yes pays that date with this payment and remembers its merchant for the cost.
    /// No is remembered, and the merchant with it when it is not one of the cost's.
    @discardableResult
    mutating func answerCostQuestion(_ q: CostQuestion, yes: Bool) -> Bool {
        let merchant = q.text.merchantKey
        return changeCosts { stored in
            guard var list = stored.costs, let i = list.firstIndex(where: { $0.id == q.costID }) else { return false }
            let other = !list[i].keys.contains(merchant) && !merchant.isEmpty
            if yes {
                stored.confirmed = (stored.confirmed ?? []) + [CostLink(movementID: q.movementID, costID: q.costID, due: q.due)]
                if other {
                    list[i].otherKeys = (list[i].otherKeys ?? []) + [merchant]
                    stored.costs = list
                }
            } else {
                stored.refused = (stored.refused ?? [])
                    + [CostRefusal(movementID: q.movementID, costID: q.costID, merchant: other ? merchant : nil)]
            }
            return true
        }
    }

    /// Payments that look like a cost's and were not matched, the likeliest first. Nothing is matched by it.
    ///
    /// Only money out that is not a transfer and pays no cost, from the last three months, for the
    /// cost's date nearest to it when that date is still owed. A merchant paid again within 20 days,
    /// or a row of groceries, eating out, transport, the car or shopping that is not the cost's own
    /// category, is everyday spending and raises nothing. Then one of:
    /// the cost's merchant, on time, with an amount 25 to 50 percent off;
    /// the cost's merchant, with the amount within 25 percent, 11 to 30 days off;
    /// a merchant of no cost, on time, within 25 percent, and either the amount within 1 percent or
    /// the cost's own category when that is home, bills, subscriptions, housing or education.
    func costQuestions(now: Date = .now, calendar: Calendar = .current) -> [CostQuestion] {
        let stored = storedCosts
        let costs = (stored.costs ?? []).filter { $0.paidBy != .family && $0.cents > 0 }
        let today = calendar.startOfDay(for: now)
        guard !costs.isEmpty, let since = calendar.date(byAdding: .day, value: -92, to: today),
              let around = calendar.date(byAdding: .day, value: -20, to: since) else { return [] }
        let book = costBook(now: now, calendar: calendar, pending: true)
        let matched = book.matchedIDs
        let out = transactions.filter { $0.cents < 0 && !$0.isTransfer && $0.date >= around && !matched.contains($0.id) }
            .map { (row: $0, key: $0.text.merchantKey, day: calendar.startOfDay(for: $0.date)) }
        let merchants = Dictionary(grouping: out) { $0.key }
        let taken = Set((stored.costs ?? []).flatMap { $0.keys + [$0.name.merchantKey] })
        let kinds = Dictionary(categories.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func days(_ a: Date, _ b: Date) -> Int { calendar.dateComponents([.day], from: a, to: b).day ?? 0 }

        var found: [(rank: Int, gap: Int, off: Int, question: CostQuestion)] = []
        for (t, key, day) in out where t.date >= since {
            guard !(merchants[key] ?? []).contains(where: { $0.row.id != t.id && abs(days($0.day, day)) <= 20 }) else { continue }
            let category = t.categoryID.flatMap { kinds[$0] }
            let everyday = category.map {
                ["cart", "fork.knife", "car", "tram", "bag"].contains($0.symbol) || $0.tax == .restaurants || $0.tax == .transport
            } ?? false
            let amount = -t.cents
            for c in costs {
                let same = c.keys.contains(key)
                let own = c.categoryID != nil && t.categoryID == c.categoryID
                guard same || !taken.contains(key), !everyday || (same && own),
                      !(stored.refused ?? []).contains(where: { $0.costID == c.id && ($0.movementID == t.id || $0.merchant == key) })
                else { continue }
                let refs = c.paidBy == .shared && c.myCents > 0 ? [c.cents, c.myCents] : [c.cents]
                func within(_ percent: Int) -> Bool { refs.contains { abs(amount - $0) * 100 <= $0 * percent } }
                let close = within(25)
                let (k, gap) = book.nearest(c, to: day)
                guard book.isOpen(c, k) else { continue }
                let reason: CostQuestion.Reason
                if same, !close, within(50), gap <= CostBook.window {
                    reason = .amount
                } else if same, close, gap > CostBook.window, gap <= 30 {
                    reason = .day
                } else if !same, close, gap <= CostBook.window {
                    let billLike = category.map {
                        [.bills, .home, .subscriptions].contains($0.role) || $0.tax == .housing || $0.tax == .education
                    } ?? false
                    guard within(1) || (own && billLike) else { continue }
                    reason = .merchant
                } else {
                    continue
                }
                found.append((same ? 0 : 1, gap, refs.map { abs(amount - $0) }.min()!,
                              CostQuestion(movementID: t.id, costID: c.id, costName: c.name, due: book.due(c, k),
                                           date: t.date, text: t.text, cents: amount, reason: reason)))
            }
        }
        return found.sorted {
            ($0.rank, $0.gap, $0.off, $1.question.date, $0.question.costID.uuidString)
                < ($1.rank, $1.gap, $1.off, $0.question.date, $1.question.costID.uuidString)
        }.map(\.question)
    }

    /// A dismissed suggestion does not come back.
    @discardableResult
    mutating func dismissCostSuggestion(_ key: String) -> Bool {
        changeCosts { stored in
            if !(stored.dismissed ?? []).contains(key) { stored.dismissed = (stored.dismissed ?? []) + [key] }
            return true
        }
    }

    /// Marks the earliest date still owed as paid, for a payment the rows do not show.
    @discardableResult
    mutating func markCostPaid(_ id: UUID, now: Date = .now, calendar: Calendar = .current) -> Bool {
        let book = costBook(now: now, calendar: calendar)
        guard var cost = regularCosts.first(where: { $0.id == id }), cost.paidBy != .family, book.owes(cost) else { return false }
        cost.paidThrough = book.nextDue(cost)
        return saveCost(cost)
    }

    // MARK: Cancelling

    @discardableResult
    mutating func cancelCost(_ id: UUID, on date: Date = .now, paidUntil: Date? = nil) -> Bool {
        guard var cost = regularCosts.first(where: { $0.id == id }) else { return false }
        cost.cancelledDate = date
        cost.paidUntil = paidUntil
        cost.acceptedThrough = nil
        return saveCost(cost)
    }

    /// "Active again". The dates from the cancellation to today are not owed, unless a payment covers one.
    @discardableResult
    mutating func reactivateCost(_ id: UUID, now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard var cost = regularCosts.first(where: { $0.id == id }), let cancelled = cost.cancelledDate else { return false }
        let from = calendar.startOfDay(for: cancelled), to = calendar.startOfDay(for: now)
        if from < to { cost.skipped = (cost.skipped ?? []) + [.init(from: from, to: to)] }
        cost.cancelledDate = nil
        cost.paidUntil = nil
        cost.acceptedThrough = nil
        return saveCost(cost)
    }

    /// For each cancelled cost and subscription, the first charge after the cancel date (and after "paid until")
    /// that the owner has not accepted. A charge is money out of about the same amount, or labelled Subscriptions.
    func lateCharges(now: Date = .now, calendar: Calendar = .current) -> [LateCharge] {
        let marks = subscriptionMarks
        let costs = regularCosts.filter { $0.cancelledDate != nil && $0.paidBy != .family }
        guard !costs.isEmpty || !marks.cancellations.isEmpty else { return [] }
        let out = transactions.filter { $0.cents < 0 && !$0.isTransfer }.sorted { $0.date < $1.date }
        /// The day of a charge: that of its pending row, when the bank booked it under a later one.
        func day(_ t: Transaction) -> Date {
            let parts = t.wasPending?.prefix { $0 != "|" }.split(separator: "-").compactMap { Int($0) } ?? []
            guard parts.count == 3,
                  let was = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return t.date }
            return min(was, t.date)
        }
        func first(_ dates: [Date?], _ charge: (Transaction) -> Bool) -> Transaction? {
            let after = dates.compactMap { $0 }.map { calendar.startOfDay(for: $0) }.max()!
            return out.first { calendar.startOfDay(for: day($0)) > after && charge($0) }
        }
        func close(_ t: Transaction, _ ref: Int) -> Bool { abs(-t.cents - ref) * 100 <= ref * 25 }
        var found: [LateCharge] = []
        if !costs.isEmpty {
            let matched = costBook(now: now, calendar: calendar, pending: true).matchedIDs
            for c in costs {
                guard let t = first([c.cancelledDate, c.paidUntil, c.acceptedThrough], { t in
                    !matched.contains(t.id) && c.keys.contains(t.text.merchantKey)
                        && (close(t, c.cents) || (c.paidBy == .shared && close(t, c.myCents)))
                }) else { continue }
                found.append(LateCharge(costID: c.id, key: c.key, name: c.name, cents: -t.cents, date: day(t)))
            }
        }
        let covered = costKeys, labels = subscriptionCategories
        for s in allSubscriptions(now: now) where !covered.contains(s.key) {
            guard let mark = marks.cancellations[s.key],
                  let t = first([mark.cancelledDate, mark.paidUntil, mark.acceptedThrough], { t in
                      t.text.merchantKey == s.key && (close(t, s.cents) || t.categoryID.map(labels.contains) == true)
                  }) else { continue }
            found.append(LateCharge(costID: nil, key: s.key, name: s.name, cents: -t.cents, date: day(t)))
        }
        return found.sorted { ($0.date, $0.name) < ($1.date, $1.name) }
    }

    /// "It was the last one": this charge is fine, a later one is reported again.
    @discardableResult
    mutating func acceptLateCharge(_ late: LateCharge) -> Bool {
        if let id = late.costID {
            guard var cost = regularCosts.first(where: { $0.id == id }) else { return false }
            cost.acceptedThrough = late.date
            return saveCost(cost)
        }
        return changeCosts {
            guard $0.cancellations?[late.key] != nil else { return false }
            $0.cancellations?[late.key]?.acceptedThrough = late.date
            return true
        }
    }

    /// `pending` also lets rows the bank has not booked yet pay a cost, as they already count as spending.
    func costBook(now: Date = .now, calendar: Calendar = .current, pending: Bool = false) -> CostBook {
        CostBook(costs: regularCosts, rows: transactions, links: costLinks, pending: pending, now: now, calendar: calendar)
    }

    /// Costs, and the subscriptions no cost covers. Those that no longer count are listed too.
    func regularItems(now: Date = .now) -> [RegularItem] {
        let costs = regularCosts
        let covered = Set(costs.flatMap { $0.keys + [$0.name.merchantKey] })
        return costs.map(RegularItem.cost)
            + allSubscriptions(now: now).filter { !covered.contains($0.key) }.map(RegularItem.subscription)
    }

    // MARK: Subscriptions

    internal var subscriptionMarks: SubscriptionMarks {
        let s = storedCosts
        return SubscriptionMarks(months: s.subscriptionMonths ?? [:], stillActive: s.stillActive ?? [:],
                                 cancellations: s.cancellations ?? [:], ignoredUnlabelled: s.ignoredUnlabelled ?? [])
    }

    /// When the owner said this merchant's subscription was cancelled.
    func cancellation(of key: String) -> SubscriptionCancellation? { storedCosts.cancellations?[key] }

    /// The owner's interval, in months. False for one that is not offered.
    @discardableResult
    mutating func setSubscriptionMonths(_ key: String, _ months: Int) -> Bool {
        guard [1, 3, 6, 12].contains(months) else { return false }
        return changeCosts {
            $0.subscriptionMonths = ($0.subscriptionMonths ?? [:]).merging([key: months]) { $1 }
            return true
        }
    }

    /// Counts it again for one and a half intervals from `now`, and takes back a cancellation.
    @discardableResult
    mutating func keepSubscription(_ key: String, now: Date = .now) -> Bool {
        changeCosts {
            $0.stillActive = ($0.stillActive ?? [:]).merging([key: now]) { $1 }
            $0.cancellations?[key] = nil
            return true
        }
    }

    @discardableResult
    mutating func cancelSubscription(_ key: String, on date: Date = .now, paidUntil: Date? = nil) -> Bool {
        changeCosts {
            let mark = SubscriptionCancellation(cancelledDate: date, paidUntil: paidUntil)
            $0.cancellations = ($0.cancellations ?? [:]).merging([key: mark]) { $1 }
            $0.stillActive?[key] = nil
            return true
        }
    }

    /// "Not regular". Whether it had a labelled payment then decides if a later label brings it back.
    mutating func markNotRegular(_ key: String) {
        if !ignoredSubscriptions.contains(key) { ignoredSubscriptions.append(key) }
        let labelled = labelledPayments()[key] != nil
        _ = changeCosts {
            var list = ($0.ignoredUnlabelled ?? []).filter { $0 != key }
            if !labelled { list.append(key) }
            $0.ignoredUnlabelled = list
            return true
        }
    }

    mutating func bringBackSubscription(_ key: String) {
        ignoredSubscriptions.removeAll { $0 == key }
        _ = changeCosts {
            $0.ignoredUnlabelled?.removeAll { $0 == key }
            return true
        }
    }

    // MARK: Adding a subscription

    /// The cost that already stands for this merchant, one not cancelled first.
    func cost(covering key: String) -> RegularCost? {
        guard !key.isEmpty else { return nil }
        let own = regularCosts.filter { $0.keys.contains(key) || $0.name.merchantKey == key }
        return own.first { $0.cancelledDate == nil } ?? own.first
    }

    /// Saves the cost of a subscription the owner added. Its merchant counts again, whatever he had said
    /// about it. A `payment` it was added from gets the Subscriptions label, as picked in its row, and
    /// with `others` the merchant's other payments get it too.
    @discardableResult
    mutating func addSubscription(_ cost: RegularCost, payment: UUID? = nil, others: Bool = true,
                                  now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard saveCost(cost) else { return false }
        reactivateCost(cost.id, now: now, calendar: calendar)
        for key in Set(cost.keys + [cost.name.merchantKey]) where !key.isEmpty {
            if cancellation(of: key) != nil { keepSubscription(key, now: now) }
            bringBackSubscription(key)
        }
        if let payment, let label = categories.first(where: { $0.role == .subscriptions })?.id {
            assign([payment], to: label, always: others)
        }
        return true
    }

    /// Call before a change: remembers which ignored merchants have no labelled payment yet, so that
    /// one labelled afterwards comes back. False when there is nothing new to remember.
    @discardableResult
    mutating func noteUnlabelledIgnores() -> Bool {
        guard !ignoredSubscriptions.isEmpty else { return false }
        let seen = Set(storedCosts.ignoredUnlabelled ?? [])
        let unseen = ignoredSubscriptions.filter { !seen.contains($0) }
        guard !unseen.isEmpty else { return false }
        let labelled = labelledPayments()
        let new = unseen.filter { labelled[$0] == nil }
        guard !new.isEmpty else { return false }
        return changeCosts {
            $0.ignoredUnlabelled = ($0.ignoredUnlabelled ?? []) + new
            return true
        }
    }

    /// What the family pays per month, its part of shared costs included.
    var familyCoversMonthlyCents: Int { familyCovers(now: .now) }
    func familyCovers(now: Date, calendar: Calendar = .current) -> Int {
        regularCosts.reduce(0) { $0 + ($1.isEnded(now: now, calendar: calendar) ? 0 : $1.familyMonthlyCents) }
    }

    /// Annual costs can only be found with 13 months of rows.
    func canFindAnnualCosts(now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard let first = transactions.map(\.date).min(),
              let limit = calendar.date(byAdding: .month, value: -13, to: now) else { return false }
        return first <= limit
    }

    /// Names to fill in while the rows are too few to find annual costs. No amounts.
    func annualCostIdeas(now: Date = .now, calendar: Calendar = .current) -> [String] {
        guard !canFindAnnualCosts(now: now, calendar: calendar) else { return [] }
        let taken = Set(regularCosts.map(\.name.folded))
        return ["Tuition", "Insurance", "Annual card fee", "Domain renewal", "App renewal"].filter { !taken.contains($0.folded) }
    }

    /// Ordinary shopping (groceries, eating out, other shopping) is never a regular cost or a subscription.
    /// Its category is the newest row's that has one, else the one the rules give.
    func isEveryday(_ rows: [Transaction]) -> Bool {
        let newest = rows.filter { $0.categoryID != nil }.max { $0.date < $1.date }
        let id = newest?.categoryID ?? knownLabel(for: rows)
        guard let category = categories.first(where: { $0.id == id }) else { return false }
        return ["cart", "fork.knife", "bag"].contains(category.symbol)
    }

    func costSuggestions(now: Date = .now, calendar: Calendar = .current) -> [CostSuggestion] {
        var taken = Set(dismissedCosts + ignoredSubscriptions)
        taken.formUnion(regularCosts.flatMap { $0.keys + [$0.name.merchantKey] })
        taken.formUnion(allSubscriptions(now: now).map(\.key))
        let matched = costBook(now: now, calendar: calendar).matchedIDs
        let out = transactions.filter { $0.cents < 0 && !$0.isTransfer && !$0.isPending && !matched.contains($0.id) }
        let annualToo = canFindAnnualCosts(now: now, calendar: calendar)
        let today = calendar.startOfDay(for: now)
        func days(_ a: Date, _ b: Date) -> Int {
            calendar.dateComponents([.day], from: calendar.startOfDay(for: a), to: calendar.startOfDay(for: b)).day ?? 0
        }
        /// Days apart within a month, so that the 31st and the 1st are close.
        func apart(_ a: Date, _ b: Date) -> Int {
            let d = abs(calendar.component(.day, from: a) - calendar.component(.day, from: b))
            return min(d, max(0, 31 - d))
        }
        return Dictionary(grouping: out) { $0.text.merchantKey }.compactMap { key, rows -> CostSuggestion? in
            guard !taken.contains(key), rows.count >= 2, !isEveryday(rows) else { return nil }
            let list = rows.sorted { $0.date > $1.date }
            // Each recent amount in turn, as the latest row may be a one-off purchase at the same merchant.
            for last in list {
                let same = list.filter { $0.date <= last.date && abs($0.cents - last.cents) * 100 <= -last.cents * 15 }
                var run = 1
                while run < same.count, (26...35).contains(days(same[run].date, same[run - 1].date)),
                      apart(same[run].date, last.date) <= 5 { run += 1 }
                let every: Int
                if run >= 3, days(last.date, today) <= 45 {
                    every = 1
                } else if annualToo, same.count >= 2, (350...380).contains(days(same[1].date, last.date)), days(last.date, today) <= 395 {
                    every = 12
                } else {
                    continue
                }
                var times = 1
                var next = last.date
                repeat {
                    next = calendar.date(byAdding: .month, value: times * every, to: last.date) ?? today
                    times += 1
                } while next < today
                return CostSuggestion(key: key, name: key.capitalized, cents: -last.cents, everyMonths: every, next: next)
            }
            return nil
        }.sorted { ($0.everyMonths, $0.key) < ($1.everyMonths, $1.key) }
    }
}

/// The costs against the rows, worked out once for one moment.
public struct CostBook {
    public let costs: [RegularCost]
    public private(set) var matches: [CostMatch] = []
    private let calendar: Calendar
    private let today: Date
    private var paid: [UUID: Set<Int>] = [:]
    /// Costs whose first date was paid before the month they were added: nothing to set aside for it.
    private var paidBeforeAdded: Set<UUID> = []

    /// Days before or after a date in which a payment still belongs to it.
    public static let window = 10

    init(costs: [RegularCost], rows: [Transaction], links: [CostLink], pending: Bool, now: Date, calendar: Calendar) {
        self.costs = costs
        self.calendar = calendar
        today = calendar.startOfDay(for: now)
        match(rows, links: links, pending: pending)
    }

    /// Every movement that paid a cost, in all of history: leave these out of usual spending and
    /// count the cost's monthly amount instead.
    public var matchedIDs: Set<UUID> { Set(matches.map(\.movementID)) }

    // MARK: Dates

    private func month(_ d: Date) -> Int {
        let c = calendar.dateComponents([.year, .month], from: d)
        return c.year! * 12 + c.month! - 1
    }

    private func days(_ a: Date, _ b: Date) -> Int { calendar.dateComponents([.day], from: a, to: b).day ?? 0 }

    /// The k-th date of a cost, counted from the first one. A month without the day takes its last.
    fileprivate func due(_ c: RegularCost, _ k: Int) -> Date {
        let date = calendar.date(byAdding: .month, value: k * c.interval, to: calendar.startOfDay(for: c.next))!
        guard c.monthOnly == true else { return date }
        let end = calendar.dateInterval(of: .month, for: date)!.end
        return calendar.date(byAdding: .day, value: -1, to: end)!
    }

    fileprivate func isPaid(_ c: RegularCost, _ k: Int) -> Bool {
        paid[c.id]?.contains(k) == true || c.paidThrough.map { due(c, k) <= calendar.startOfDay(for: $0) } == true
    }

    /// The date of a cost closest to a day, and how many days off it is. A month alone is on time all through it.
    fileprivate func nearest(_ c: RegularCost, to day: Date) -> (k: Int, gap: Int) {
        let near = Int((Double(month(day) - month(c.next)) / Double(c.interval)).rounded())
        return ((near - 1)...(near + 1)).map { k -> (k: Int, gap: Int) in
            let date = due(c, k)
            let start = c.monthOnly == true ? calendar.dateInterval(of: .month, for: date)!.start : date
            return (k, day < start ? days(day, start) : max(0, days(date, day)))
        }.min { $0.gap < $1.gap }!
    }

    private func isAfterCancel(_ c: RegularCost, _ k: Int) -> Bool {
        c.cancelledDate.map { due(c, k) >= calendar.startOfDay(for: $0) } ?? false
    }

    /// Passed while it was cancelled, before the owner took it back.
    private func isSkipped(_ c: RegularCost, _ k: Int) -> Bool {
        guard let skipped = c.skipped else { return false }
        let date = due(c, k)
        return skipped.contains { date >= calendar.startOfDay(for: $0.from) && date < calendar.startOfDay(for: $0.to) }
    }

    fileprivate func isOpen(_ c: RegularCost, _ k: Int) -> Bool { !isPaid(c, k) && !isSkipped(c, k) && !isAfterCancel(c, k) }

    private func firstOpen(_ c: RegularCost, from start: Int = 0) -> Int {
        var k = start
        while isPaid(c, k) || isSkipped(c, k) { k += 1 }
        return k
    }

    private func hasEnded(_ c: RegularCost) -> Bool { c.isEnded(now: today, calendar: calendar) }

    /// Whether the date `nextDue` gives is still to be paid. False once only dates from the cancellation on are left.
    public func owes(_ c: RegularCost) -> Bool {
        guard c.paidBy == .family else { return !isAfterCancel(c, firstOpen(c)) }
        return c.cancelledDate.map { nextDue(c) < calendar.startOfDay(for: $0) } ?? true
    }

    /// The earliest date still owed. A family-paid cost just rolls on.
    public func nextDue(_ c: RegularCost) -> Date {
        guard c.paidBy == .family else { return due(c, firstOpen(c)) }
        var k = 0
        while due(c, k) < today { k += 1 }
        return due(c, k)
    }

    public func isOverdue(_ c: RegularCost) -> Bool { c.paidBy != .family && owes(c) && nextDue(c) < today }

    /// The dates from one day to another, both included, that are not paid.
    public func due(from: Date, to: Date) -> [CostDue] {
        let from = calendar.startOfDay(for: from), to = calendar.startOfDay(for: to)
        var out: [CostDue] = []
        for c in costs {
            var k = 0
            while due(c, k) <= to {
                if due(c, k) >= from, isOpen(c, k) {
                    out.append(CostDue(costID: c.id, date: due(c, k), myCents: c.myCents, monthOnly: c.monthOnly == true))
                }
                k += 1
            }
        }
        return out.sorted { $0.date < $1.date }
    }

    // MARK: Setting aside

    /// Whole cents that differ by at most one and add up to the total.
    public static func split(_ total: Int, into n: Int) -> [Int] {
        let n = max(1, n)
        return (0..<n).map { total / n + ($0 < total % n ? 1 : 0) }
    }

    private func firstMissing(_ c: RegularCost) -> Int { max(0, c.myCents - max(0, c.alreadyPutByCents ?? 0)) }

    /// The monthly parts until the first date, from the month the cost was added.
    public func firstCycleParts(_ c: RegularCost) -> [Int] {
        guard c.interval > 1 else { return [c.myCents] }
        let missing = paidBeforeAdded.contains(c.id) ? 0 : firstMissing(c)
        return Self.split(missing, into: month(due(c, 0)) - month(c.added) + 1)
    }

    /// The monthly parts of every cycle after the first.
    public func laterParts(_ c: RegularCost) -> [Int] { Self.split(c.myCents, into: c.interval) }

    /// What to set aside for this cost in the month of `date`. A monthly cost is simply its own amount.
    public func setAside(_ c: RegularCost, in date: Date) -> Int {
        if c.isEnded(now: date, calendar: calendar) { return 0 }
        guard c.interval > 1 else { return c.myCents }
        let m = month(date), first = month(due(c, 0)), added = month(c.added)
        if c.cancelledDate != nil {
            // Nothing for a date that will not come.
            var k = 0
            while month(due(c, k)) < m { k += 1 }
            if isAfterCancel(c, k) { return 0 }
        }
        if m <= max(first, added) {
            let parts = firstCycleParts(c), i = m - added
            var cents = parts.indices.contains(i) ? parts[i] : 0
            // Added after the first date's month: the next cycle's months already gone are caught up now.
            if i == 0, added > first { cents += laterParts(c).prefix(added - first).reduce(0, +) }
            return cents
        }
        // After the first date's month; a cost added when already overdue has had everything up to `added`.
        guard m > first else { return 0 }
        return laterParts(c)[(m - first - 1) % c.interval]
    }

    /// Put by for cycle k through the month before `end`.
    private func saved(_ c: RegularCost, cycle k: Int, before end: Int) -> Int {
        guard k > 0 else {
            let gone = max(0, end - month(c.added))
            let put = min(max(0, c.alreadyPutByCents ?? 0), c.myCents)
            return put + firstCycleParts(c).prefix(gone).reduce(0, +)
        }
        let gone = max(0, end - month(due(c, k - 1)) - 1)
        return laterParts(c).prefix(gone).reduce(0, +)
    }

    /// What should be in hand by now: the parts of the months gone, and all of anything overdue.
    public func shouldBePutBy(_ c: RegularCost, asOf date: Date) -> Int {
        guard c.interval > 1, c.myCents > 0 else { return 0 }
        let m = month(date)
        var k = 0, owed = 0
        while month(due(c, k)) < m {
            if isOpen(c, k) { owed += c.myCents }
            k += 1
        }
        let open = firstOpen(c, from: k)
        return isAfterCancel(c, open) ? owed : owed + saved(c, cycle: open, before: m)
    }

    /// The real amount of the latest payment, when it is not the set one: ask "update the amount?".
    public func amountQuestion(_ c: RegularCost) -> Int? {
        let since = calendar.startOfDay(for: c.added)
        guard !hasEnded(c), let last = matches.filter({ $0.costID == c.id && $0.date >= since }).max(by: { $0.date < $1.date }),
              last.cents != c.cents, last.cents != c.myCents, last.cents != c.keptCents else { return nil }
        return last.cents
    }

    /// My set monthly amounts of one kind.
    public func myMonthlyCents(_ importance: RegularCost.Importance) -> Int {
        costs.reduce(0) { $0 + ($1.importance == importance && !hasEnded($1) ? $1.myMonthlyCents : 0) }
    }

    // MARK: Matching

    /// The closest pairs first, so that a movement pays one date of one cost and a date is paid once.
    private mutating func match(_ rows: [Transaction], links: [CostLink], pending: Bool) {
        struct Pair { let gap, off, row, cost, k: Int }
        var byKey: [String: [Int]] = [:]
        for i in costs.indices where costs[i].paidBy != .family && costs[i].cents > 0 {
            for key in Set(costs[i].keys) { byKey[key, default: []].append(i) }
        }
        guard !byKey.isEmpty else { return }
        var usedRows: Set<Int> = []
        // What the owner said first, whatever the amount and the day.
        if !links.isEmpty {
            let places = Dictionary(rows.indices.map { (rows[$0].id, $0) }, uniquingKeysWith: { a, _ in a })
            for link in links {
                guard let r = places[link.movementID], !usedRows.contains(r), rows[r].cents < 0, !rows[r].isTransfer,
                      pending || !rows[r].isPending,
                      let c = costs.first(where: { $0.id == link.costID && $0.paidBy != .family && $0.cents > 0 }) else { continue }
                let k = nearest(c, to: calendar.startOfDay(for: link.due)).k
                guard paid[c.id]?.contains(k) != true else { continue }
                usedRows.insert(r)
                pay(c, k, with: rows[r])
            }
        }
        var pairs: [Pair] = []
        for (r, t) in rows.enumerated() where t.cents < 0 && !t.isTransfer && (pending || !t.isPending) {
            guard let candidates = byKey[t.text.merchantKey] else { continue }
            let amount = -t.cents, day = calendar.startOfDay(for: t.date)
            for i in candidates {
                let c = costs[i]
                func close(_ ref: Int) -> Bool { abs(amount - ref) * 100 <= ref * 25 }
                guard close(c.cents) || (c.paidBy == .shared && close(c.myCents)) else { continue }
                let near = Int((Double(month(day) - month(c.next)) / Double(c.interval)).rounded())
                for k in (near - 1)...(near + 1) {
                    let date = due(c, k)
                    let start = c.monthOnly == true ? calendar.dateInterval(of: .month, for: date)!.start : date
                    guard days(day, start) <= Self.window, days(date, day) <= Self.window else { continue }
                    // A charge from the cancel day on does not pay a date that is not owed.
                    if let cancelled = c.cancelledDate, day >= calendar.startOfDay(for: cancelled), isAfterCancel(c, k) { continue }
                    let gap = day < start ? days(day, start) : max(0, days(date, day))
                    pairs.append(Pair(gap: gap, off: abs(amount - c.cents), row: r, cost: i, k: k))
                }
            }
        }
        pairs.sort { ($0.gap, $0.off, $0.cost, $0.k, $0.row) < ($1.gap, $1.off, $1.cost, $1.k, $1.row) }
        for p in pairs {
            let c = costs[p.cost]
            guard !usedRows.contains(p.row), paid[c.id]?.contains(p.k) != true else { continue }
            usedRows.insert(p.row)
            pay(c, p.k, with: rows[p.row])
        }
        matches.sort { $0.date < $1.date }
    }

    private mutating func pay(_ c: RegularCost, _ k: Int, with t: Transaction) {
        paid[c.id, default: []].insert(k)
        let amount = -t.cents
        let share = c.paidBy == .shared ? min(c.myCents, amount) : amount
        // Nothing was put by for a monthly cost, or before the cost was kept here.
        var covered = 0
        let added = month(c.added), dueMonth = month(due(c, k))
        if k == 0, month(t.date) < added { paidBeforeAdded.insert(c.id) }
        if c.interval > 1, dueMonth >= added || month(t.date) >= added {
            // All the parts of the cycle, those still to come too: they count in their own months.
            covered = min(share, saved(c, cycle: max(0, k), before: max(dueMonth, added) + 1))
        }
        matches.append(CostMatch(movementID: t.id, costID: c.id, due: due(c, k), date: t.date, cents: amount,
                                 coveredCents: covered, spendingCents: share - covered))
    }
}
