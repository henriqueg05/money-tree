import Foundation

// Taking back a change to transactions, labels, regular costs and subscriptions. Only those are remembered:
// the rows, the rules, the categories, the merchants marked "Not regular", the bank's open questions, what
// the change did to starting balances, and the sections below.
// Bank links, consent, dates and unknown sections are never put back. Held in memory only.

/// The sections that go with transactions, labels and regular costs.
private let undoneSections = ["import", "names", "results", "labelCorrections", "regularCosts"]

/// Who changed the data.
public enum ChangeKind: Sendable {
    /// The owner, on transactions or labels.
    case owner
    /// The owner, on an account itself. No step: a starting balance typed there stays.
    case account
    /// The bank link. Rows it brought cannot be taken back, as the next update may not fetch them again.
    case bank
}

/// What one change replaced. A part the change left alone is not kept.
struct UndoStep {
    private var transactions: [Transaction]?
    private var rules: [Rule]?
    private var categories: [Category]?
    private var questions: [BankQuestion]?
    private var ignored: [String]?
    private var openings: [UUID: (was: Int, now: Int)] = [:]
    /// Nil inside: there was no such section.
    private var sections: [String: JSONValue?] = [:]

    /// Nil when nothing that can be taken back differs. Both must have the same accounts.
    init?(before: VaultData, after: VaultData) {
        if before.transactions != after.transactions { transactions = before.transactions }
        if before.rules != after.rules { rules = before.rules }
        if before.categories != after.categories { categories = before.categories }
        if before.bank?.questions ?? [] != after.bank?.questions ?? [] { questions = before.bank?.questions ?? [] }
        if before.ignoredSubscriptions != after.ignoredSubscriptions { ignored = before.ignoredSubscriptions }
        for now in after.accounts {
            if let was = before.accounts.first(where: { $0.id == now.id }), was.openingCents != now.openingCents {
                openings[now.id] = (was.openingCents, now.openingCents)
            }
        }
        for key in undoneSections where before.sections.raw(for: key) != after.sections.raw(for: key) {
            sections.updateValue(before.sections.raw(for: key), forKey: key)
        }
        if transactions == nil && rules == nil && categories == nil && questions == nil && ignored == nil
            && openings.isEmpty && sections.isEmpty {
            return nil
        }
    }

    func putBack(into data: inout VaultData) {
        if let transactions { data.transactions = transactions }
        if let rules { data.rules = rules }
        if let categories { data.categories = categories }
        if let questions { data.bank?.questions = questions }
        if let ignored { data.ignoredSubscriptions = ignored }
        for (id, balance) in openings {
            // A starting balance changed since then stays as it is.
            if let i = data.accounts.firstIndex(where: { $0.id == id }), data.accounts[i].openingCents == balance.now {
                data.accounts[i].openingCents = balance.was
            }
        }
        for (key, was) in sections {
            data.sections.remove(key)
            // A stored value always encodes again.
            if let was { try? data.sections.set(was, for: key) }
        }
    }
}

/// The last changes, newest last.
public struct UndoHistory {
    public static let limit = 20
    private var steps: [UndoStep] = []
    public init() {}
    public var isEmpty: Bool { steps.isEmpty }

    /// Call after every change. An account added or removed clears the history, so that no row can
    /// come back without its account. So does a bank update that touched what a step would put back.
    public mutating func record(before: VaultData, after: VaultData, by kind: ChangeKind) {
        guard Set(before.accounts.map(\.id)) == Set(after.accounts.map(\.id)) else { steps = []; return }
        guard kind != .account, let step = UndoStep(before: before, after: after) else { return }
        if kind == .bank { steps = []; return }
        steps.append(step)
        if steps.count > Self.limit { steps.removeFirst(steps.count - Self.limit) }
    }

    /// False when there is nothing to take back.
    public mutating func undo(_ data: inout VaultData) -> Bool {
        guard let step = steps.popLast() else { return false }
        step.putBack(into: &data)
        return true
    }
}
