import Foundation

// A category that counts as one result, such as Casino: only its net of a month is money in or out.

private let resultsSection = "results"

public extension VaultData {
    /// What the owner has chosen, by category id.
    private var resultChoices: [String: Bool] { (try? sections.value([String: Bool].self, for: resultsSection)) ?? [:] }

    /// Until the owner chooses, on for the category called Casino.
    func countsAsOneResult(_ id: UUID) -> Bool {
        resultChoices[id.uuidString] ?? categories.contains { $0.id == id && $0.name.folded == "CASINO" }
    }

    /// False, and nothing changes, when the stored choices cannot be read.
    @discardableResult
    mutating func setCountsAsOneResult(_ on: Bool, for id: UUID) -> Bool {
        do {
            var choices = try sections.value([String: Bool].self, for: resultsSection) ?? [:]
            choices[id.uuidString] = on
            try sections.set(choices, for: resultsSection)
            return true
        } catch {
            return false
        }
    }

    /// The month's net of each such category that has rows in it, positive when more came in.
    func oneResults(_ month: Date) -> [UUID: Int] {
        let single = Set(categories.map(\.id).filter { countsAsOneResult($0) })
        var out: [UUID: Int] = [:]
        for t in inMonth(month) {
            if let c = t.categoryID, single.contains(c) { out[c, default: 0] += t.cents }
        }
        return out
    }

    /// The month's money in and out, with each such category counted by its net alone.
    func sides(_ month: Date) -> (income: Int, spent: Int) {
        let nets = oneResults(month)
        var income = 0, spent = 0
        for t in inMonth(month) where t.categoryID.map({ nets[$0] == nil }) ?? true {
            if t.cents > 0 { income += t.cents } else { spent -= t.cents }
        }
        for net in nets.values {
            if net > 0 { income += net } else { spent -= net }
        }
        return (income, spent)
    }
}
