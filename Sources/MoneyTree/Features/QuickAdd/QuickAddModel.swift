import Foundation
import MoneyCore

/// The switch "Show balance in the menu bar". Off until the owner turns it on.
enum MenuBarBalance {
    static let key = "menu-bar-balance"
    static func isOn(_ defaults: UserDefaults) -> Bool { defaults.bool(forKey: key) }

    /// The one rule for showing the balance in the menu bar and under it. Nil means no figure.
    /// The menu bar is not reliably left out of screen captures, so that switch hides it too.
    @MainActor static func text(_ store: Store, on: Bool) -> String? {
        guard store.phase == .open, on, !store.amountsHidden, !store.hideFromCapture else { return nil }
        return store.money(store.data.cashCents)
    }
}

extension Store {
    /// Adds the typed line, or nothing when the app is locked or the line does not read.
    @discardableResult
    func quickAdd(_ raw: String, now: Date = .now, calendar: Calendar = .current) -> Transaction? {
        guard phase == .open,
              let entry = QuickEntry.parse(raw, accounts: data.accounts, now: now, calendar: calendar),
              let account = account(entry.accountID) else { return nil }
        // A card payment is not booked yet. Pending lets the statement settle it, not add it again.
        var t = Transaction(accountID: account.id, date: entry.date, text: entry.text.hidingLongNumbers,
                            cents: entry.cents, pending: account.kind == .current)
        change { d in
            t.categoryID = d.category(for: t.text)
            d.transactions.upsert(t)
        }
        return t
    }
}

/// What is typed and what was just added. Neither outlives a lock.
@MainActor final class QuickAddModel: ObservableObject {
    @Published private var typed = ""
    @Published private var addedID: UUID?
    /// The lock count when the two above were set.
    private var stamp = 0

    private func isCurrent(_ store: Store) -> Bool { store.phase == .open && stamp == store.lockCount }
    func text(_ store: Store) -> String { isCurrent(store) ? typed : "" }
    /// Gone again once it is undone or deleted.
    func added(_ store: Store) -> Transaction? { isCurrent(store) ? addedID.flatMap { store.transaction($0) } : nil }

    func type(_ text: String, _ store: Store) {
        guard store.phase == .open else { return forget() }
        if !isCurrent(store) || !text.isEmpty { addedID = nil }
        typed = text
        stamp = store.lockCount
    }

    func submit(_ store: Store) {
        guard let t = store.quickAdd(text(store)) else { return }
        typed = ""
        addedID = t.id
    }

    func forget() {
        typed = ""
        addedID = nil
    }
}
