import Foundation

// Charges worth a second look: one far above the merchant's usual, the same one twice, and a regular one
// that did not come. Nothing here changes a transaction.

private let unusualSection = "unusual"

/// What the owner has said is fine for one merchant. Fields stay optional, so that older files open.
private struct Fine: Codable {
    /// Large charges up to this amount are expected.
    var largeCents: Int?
    var doubleOff: Bool?
    var missedOff: Bool?
}

public struct Unusual: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// Far above the middle of the charges before it.
        case large(usualCents: Int)
        /// The same amount as a charge made on `first`.
        case double(first: Date)
        /// A regular charge that was expected and is not there.
        case missed
    }

    /// The merchant key.
    public let key: String
    /// The bank's text of the charge, for naming the merchant.
    public let text: String
    /// Without its sign.
    public let cents: Int
    /// Of the charge, of the second one of two, or when it was expected.
    public let date: Date
    public let kind: Kind

    public var id: String {
        switch kind {
        case .large: "large " + key
        case .double: "double " + key
        case .missed: "missed " + key
        }
    }
}

public extension VaultData {
    /// Newest first. Empty when what the owner said is fine cannot be read, as it could not be added to.
    func unusual(now: Date = .now) -> [Unusual] {
        let fine: [String: Fine]
        do { fine = try sections.value([String: Fine].self, for: unusualSection) ?? [:] }
        catch { return [] }

        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        func days(_ from: Date, _ to: Date) -> Int {
            cal.dateComponents([.day], from: cal.startOfDay(for: from), to: cal.startOfDay(for: to)).day ?? 0
        }
        func isRecent(_ date: Date) -> Bool { (0...30).contains(days(date, today)) }

        // Every charge, pending ones too, by merchant and oldest first.
        var keys: [String: String] = [:]
        var charges: [String: [Transaction]] = [:]
        for t in transactions where t.cents < 0 && !t.isTransfer {
            let key = keys[t.text] ?? t.text.merchantKey
            keys[t.text] = key
            if !key.isEmpty { charges[key, default: []].append(t) }
        }
        for key in charges.keys { charges[key]?.sort { $0.date < $1.date } }

        var out: [Unusual] = []
        for (key, all) in charges {
            let booked = all.filter { !$0.isPending }

            // The newest charge that stands out. An older one was lower, so one line is enough.
            for t in booked.reversed() where isRecent(t.date) {
                let earlier = booked.filter { $0.date < t.date }.map { -$0.cents }.sorted()
                let cents = -t.cents
                guard earlier.count >= 3, cents > (fine[key]?.largeCents ?? 0), cents > earlier.last! else { continue }
                // Twice the median, so that an even count stays in whole cents.
                let doubled = earlier[(earlier.count - 1) / 2] + earlier[earlier.count / 2]
                guard cents >= doubled, 2 * cents - doubled >= 2_000 else { continue }
                out.append(Unusual(key: key, text: t.text, cents: cents, date: t.date, kind: .large(usualCents: doubled / 2)))
                break
            }

            // Only the merchant's first pair ever: one that has had a pair before does this by habit.
            if fine[key]?.doubleOff != true {
                var last: [Int: Date] = [:]
                for t in booked {
                    if let first = last[t.cents], days(first, t.date) <= 2 {
                        if isRecent(t.date) {
                            out.append(Unusual(key: key, text: t.text, cents: -t.cents, date: t.date, kind: .double(first: first)))
                        }
                        break
                    }
                    last[t.cents] = t.date
                }
            }
        }

        // Asked as of 35 days ago, so that a charge that stopped coming is still on the list.
        let before = now.addingTimeInterval(-35 * 86_400)
        var latest: [UUID: Date] = [:]
        for t in transactions { latest[t.accountID] = max(latest[t.accountID] ?? t.date, t.date) }
        // One that stopped counting by today is not missed.
        let off = Set(allSubscriptions(now: now).filter { !$0.active }.map(\.key)), labels = subscriptionCategories
        // Nor is one with an assumed interval, a date from the cancellation on, or one from before the
        // owner said it was still active.
        let kept = subscriptionMarks.stillActive
        for s in subscriptions(now: before) where !off.contains(s.key) && fine[s.key]?.missedOff != true && days(s.next, today) > 5
            && !s.assumed && s.expects(s.next) && kept[s.key].map({ $0 > s.next }) != true {
            let own = charges[s.key]?.filter { !s.labelled || $0.categoryID.map(labels.contains) == true }
            guard let all = own, let last = all.last(where: { !$0.isPending }),
                  // Without later rows in that account, the statement is just not imported yet.
                  let seen = latest[last.accountID], days(s.next, seen) >= 5,
                  // The last charge itself does not count: a weekly one is less than 10 days before the next.
                  !all.contains(where: { $0.date > last.date && days($0.date, s.next) <= 10 }) else { continue }
            out.append(Unusual(key: s.key, text: last.text, cents: s.cents, date: s.next, kind: .missed))
        }
        return out.sorted { $0.date != $1.date ? $0.date > $1.date : $0.id < $1.id }
    }

    /// The owner says this one is fine. False, and nothing changes, when what is stored cannot be read.
    @discardableResult
    mutating func acceptUnusual(_ u: Unusual) -> Bool {
        do {
            var fine = try sections.value([String: Fine].self, for: unusualSection) ?? [:]
            var merchant = fine[u.key] ?? Fine()
            switch u.kind {
            case .large: merchant.largeCents = max(merchant.largeCents ?? 0, u.cents)
            case .double: merchant.doubleOff = true
            case .missed: merchant.missedOff = true
            }
            fine[u.key] = merchant
            try sections.set(fine, for: unusualSection)
            return true
        } catch {
            return false
        }
    }
}
