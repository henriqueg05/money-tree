import BankShared
import Foundation

// The rules around the bank link that are not about matching rows: when to warn or update, and
// what the owner's choice of accounts does to the data.

/// Where the bank's consent stands.
public enum ConsentState: Equatable { case fine, endsSoon, ended }

/// What the owner chose for a bank account that was not set up yet.
public enum BankChoice: Hashable {
    case skip, new
    case existing(UUID)
}

public enum BankRules {
    public static func consent(ends: Date?, now: Date = .now) -> ConsentState {
        guard let ends else { return .fine }
        if ends <= now { return .ended }
        let week = Calendar.current.date(byAdding: .day, value: 7, to: now) ?? now
        return ends <= week ? .endsSoon : .fine
    }

    /// An update on unlock is due after 6 hours.
    public static func updateIsDue(last: Date?, now: Date = .now) -> Bool {
        last.map { now.timeIntervalSince($0) > 6 * 3600 } ?? true
    }

    /// Later updates ask for 30 days only, so anything longer ago may have left a hole.
    public static func mayHaveGap(last: Date?, now: Date = .now) -> Bool {
        last.map { now.timeIntervalSince($0) > 30 * 86_400 } ?? false
    }
}

/// What applying a fetch did.
public struct BankApplied: Equatable {
    public var added = 0, settled = 0
    /// Accounts here that were merged into.
    public var merged: Set<UUID> = []
    /// Pending rows the bank no longer lists. Not removed.
    public var gone: [UUID] = []
    public init() {}
}

public extension VaultData {
    /// The account here that a bank account goes into. Nil when not imported, or since deleted.
    func bankTarget(_ link: BankLink) -> UUID? {
        link.accountID.flatMap { id in accounts.contains { $0.id == id } ? id : nil }
    }

    /// Keys of fetched or listed accounts that the owner has not decided about.
    func unknownBankKeys(_ keys: [String]) -> [String] {
        let known = Set((bank?.links ?? []).map(\.key))
        return keys.filter { !known.contains($0) }
    }

    /// Two bank accounts may not go into one, counting those already linked.
    func bankChoicesClash(_ choices: [String: BankChoice]) -> Bool {
        var used = Set((bank?.links ?? []).filter { choices[$0.key] == nil }.compactMap { bankTarget($0) })
        for case .existing(let id) in choices.values where !used.insert(id).inserted { return true }
        return false
    }

    /// Takes a fetch in: sets up the accounts chosen, and merges every linked one. An account with a failure
    /// is left alone, and one that was to be set up stays undecided. Choices that clash change nothing.
    @discardableResult
    mutating func applyBank(_ fetched: [BankAccountData], choices: [String: BankChoice] = [:],
                            consentEnds: Date?, now: Date = .now) -> BankApplied {
        var done = BankApplied()
        guard !bankChoicesClash(choices), bank != nil || !choices.isEmpty else { return done }
        var state = bank ?? BankState()
        var failed = false
        for item in fetched {
            let key = item.account.key
            var link: BankLink
            if let i = state.links.firstIndex(where: { $0.key == key }) {
                link = state.links[i]
                if item.failure != nil { if bankTarget(link) != nil { failed = true }; continue }
            } else {
                guard item.failure == nil, let choice = choices[key] else { continue }
                link = BankLink(key: key, name: item.account.name)
                switch choice {
                case .skip: break
                case .existing(let id):
                    guard accounts.contains(where: { $0.id == id }) else { continue }
                    link.accountID = id
                case .new:
                    // Without the bank's balance the starting balance cannot be worked out.
                    guard let cents = item.bookedCents else { continue }
                    let taken = accounts.contains { $0.name.folded == item.account.name.folded }
                    let account = Account(name: taken ? "\(item.account.name) \(item.account.ibanTail)" : item.account.name,
                                          kind: .current, openingCents: Self.openingCents(rows: item.rows, bankCents: cents))
                    accounts.append(account)
                    link.accountID = account.id
                }
            }
            link.name = item.account.name
            link.bankCents = item.bookedCents ?? link.bankCents
            if let i = state.links.firstIndex(where: { $0.key == key }) { state.links[i] = link } else { state.links.append(link) }
            guard let target = bankTarget(link) else { continue }
            bank = state // the merge reads and writes the questions
            let result = mergeBank(item.rows, into: target, keepingTodaysBalance: true)
            state = bank ?? state
            done.added += result.added; done.settled += result.settled
            done.gone += result.gone.map(\.id)
            done.merged.insert(target)
        }
        state.consentEnds = consentEnds ?? state.consentEnds
        if !failed { state.lastUpdate = now }
        bank = state
        return done
    }

    /// The link goes; every transaction and account stays.
    mutating func disconnectBank() { bank = nil }

    /// The owner keeps a pending row the bank no longer lists. It counts as entered by hand from now on.
    mutating func keepGonePending(_ id: UUID) {
        for i in transactions.indices where transactions[i].id == id && transactions[i].isPending { transactions[i].fromBank = nil }
    }
}
