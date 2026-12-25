import MoneyCore
import MoneyUI
import SwiftUI

struct AccountsScreen: View {
    var body: some View {
        Features.aroundAccounts { AccountsPage(additions: $0) }
    }
}

private struct AccountsPage: View {
    @EnvironmentObject var store: Store
    let additions: AccountsAdditions
    @State private var editing: Account?
    @State private var checking = false
    var body: some View {
        Page(title: "Accounts") {
            HStack {
                if let actions = additions.actions { actions }
                Button("Check a statement") { checking = true }.disabled(store.data.accounts.isEmpty)
                Button("Add an account") { editing = Account(name: "", kind: .current) }.buttonStyle(.borderedProminent)
            }
        } content: {
            if let cards = additions.cards { cards }
            Card {
                if store.data.accounts.isEmpty { EmptyState(title: "No accounts yet", text: "Start with Montepio. Add your wallet too if you use cash.") }
                ForEach(store.data.accounts) { a in
                    ListRow(title: a.name, detail: a.kind.rawValue, action: { editing = a }) {
                        Balances(account: a, font: Theme.figureRow)
                    }
                    if a.id != store.data.accounts.last?.id { Divider() }
                }
            }
        }
        .sheet(item: $editing) { AccountForm(account: $0) }
        .sheet(isPresented: $checking) { Features.checkSheet() }
    }
}

struct AccountForm: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State var account: Account
    @State private var balance: Int?
    @State private var overdrawn: Bool
    @State private var bankText = ""
    @State private var bankOverdrawn = false
    @State private var confirm = false
    init(account: Account) { _account = State(initialValue: account); _overdrawn = State(initialValue: account.openingCents < 0); _balance = State(initialValue: account.openingCents == 0 ? nil : account.openingCents) }
    /// Filled in, it decides the starting balance. Its own text field, to tell empty from unreadable.
    private var bankFilled: Bool { !bankText.trimmingCharacters(in: .whitespaces).isEmpty }
    private var bankNow: Int? { Money.parse(bankText).map { abs($0) * (bankOverdrawn ? -1 : 1) } }
    var body: some View {
        EditSheet(title: "Account", ok: !account.name.isEmpty && (!bankFilled || bankNow != nil)) {
            TextField("Name", text: $account.name)
            Picker("Kind", selection: $account.kind) { ForEach(AccountKind.allCases) { Text($0.rawValue).tag($0) } }
            MoneyField(title: "Balance before the first transaction (€)", cents: $balance).disabled(bankFilled)
            Toggle("That balance was negative", isOn: $overdrawn).disabled(bankFilled)
            TextField("Balance at the bank now (€)", text: $bankText, prompt: Text("Optional"))
                .opacity(store.covered ? 0 : 1)
            Toggle("The bank balance is negative", isOn: $bankOverdrawn)
            if let bankNow {
                LabeledContent("Starting balance worked out", value: store.money(store.data.openingCents(for: account.id, balanceNow: bankNow)))
            } else if bankFilled {
                Text("That is not an amount.").foregroundStyle(Theme.clay)
            }
            if store.data.accounts.contains(where: { $0.id == account.id }) {
                Button("Delete account and its transactions", role: .destructive) { confirm = true }
            }
        } save: {
            account.openingCents = bankNow.map { store.data.openingCents(for: account.id, balanceNow: $0) }
                ?? abs(balance ?? 0) * (overdrawn ? -1 : 1)
            store.change(by: .account) { $0.accounts.upsert(account) }
        }
        .confirmDelete("Delete \(account.name) and all its transactions? This cannot be undone.", isPresented: $confirm) {
            store.change { d in d.accounts.remove(id: account.id); d.transactions.removeAll { $0.accountID == account.id } }
            dismiss()
        }
    }
}
