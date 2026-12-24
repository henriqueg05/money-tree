import MoneyCore
import MoneyUI
import SwiftUI

struct TransactionsScreen: View {
    @EnvironmentObject var store: Store
    @State private var search = ""
    @State private var filter: UUID?
    @State private var onlyMissing = false
    @State private var onlyPending = false
    @State private var selection: Set<UUID> = []
    @State private var editing: Transaction?
    @State private var adding = false
    @State private var importing = false
    @State private var confirmingDelete = false
    @State private var newCategoryFor: Transaction?

    private var rows: [Transaction] {
        store.derived.rows(.init(account: filter, onlyMissing: onlyMissing, onlyPending: onlyPending, search: search.folded))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Transactions").font(Theme.pageTitle)
                Spacer()
                Button("Import statement") { importing = true }
                Button("Add") { adding = true }.buttonStyle(.borderedProminent).keyboardShortcut("n")
            }
            .disabled(store.data.accounts.isEmpty)
            .padding([.horizontal, .top], Theme.pageInset).padding(.bottom, 14)
            HStack(spacing: 14) {
                TextField("Search", text: $search, prompt: Text("Search descriptions and notes")).textFieldStyle(.roundedBorder).frame(maxWidth: 320)
                Picker("Account", selection: $filter) {
                    Text("All accounts").tag(UUID?.none)
                    ForEach(store.data.accounts) { Text($0.name).tag(UUID?.some($0.id)) }
                }.frame(maxWidth: 240)
                Toggle("Without a category", isOn: $onlyMissing)
                Toggle("Pending only", isOn: $onlyPending)
                Spacer()
            }
            .padding(.horizontal, Theme.pageInset).padding(.bottom, 12)
            if store.data.accounts.isEmpty {
                EmptyState(title: "No accounts yet", text: "Add an account first. Transactions belong to one.")
                Spacer()
            } else {
                Table(rows, selection: $selection) {
                    TableColumn("Date") { Text($0.date.formatted(.dateTime.day().month().year())).quiet() }.width(100)
                    TableColumn("Description") { t in description(t) }.width(min: 220, ideal: 330)
                    TableColumn("Category") { t in
                        if t.isTransfer { Label("Transfer", systemImage: "arrow.left.arrow.right").quiet() }
                        else { categoryMenu(t) }
                    }.width(min: 120, ideal: 150)
                    TableColumn("Account") { t in Text(store.account(t.accountID)?.name ?? "").quiet() }.width(min: 90, ideal: 130)
                    TableColumn("Amount") { t in
                        Amount(t.cents, sign: true).monospacedDigit()
                            .foregroundStyle(t.isTransfer ? Theme.soft : t.cents > 0 ? Theme.green : Theme.ink)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .showsMoney(store) // a table cell is hosted on its own
                    }.width(110)
                }
                .contextMenu(forSelectionType: UUID.self) { ids in
                    if !ids.isEmpty {
                        Menu("Set category") { ForEach(store.data.categories) { c in Button(c.name) { store.setCategory(ids, c.id, always: false) } } }
                        Menu("Always use for this merchant") { ForEach(store.data.categories) { c in Button(c.name) { store.setCategory(ids, c.id, always: true) } } }
                        Button("Transfer on or off") {
                            store.change { d in for i in d.transactions.indices where ids.contains(d.transactions[i].id) { d.transactions[i].isTransfer.toggle() } }
                        }
                        Divider()
                        Button("Delete", role: .destructive) { selection = ids; confirmingDelete = true }
                    }
                } primaryAction: { ids in editing = ids.lazy.compactMap { store.transaction($0) }.first }
            }
        }
        .background(Theme.paper)
        .sheet(isPresented: $adding) { TransactionForm(existing: nil) }
        .sheet(item: $editing) { TransactionForm(existing: $0) }
        .sheet(isPresented: $importing) { Features.importSheet() }
        .sheet(item: $newCategoryFor) { CategoryForm(existing: nil, row: $0) }
        .confirmDelete("Delete \(selection.count) transaction\(selection.count == 1 ? "" : "s")? This cannot be undone.", isPresented: $confirmingDelete) {
            store.change { d in d.transactions.removeAll { selection.contains($0.id) } }
            selection = []
        }
    }

    private func description(_ t: Transaction) -> some View {
        HStack(spacing: 10) {
            Text(t.text).lineLimit(1)
            if t.isPending {
                let stale = t.isStale()
                Label(stale ? "Still pending?" : "Pending", systemImage: "clock")
                    .foregroundStyle(stale ? Theme.clay : Theme.soft).fixedSize()
            }
        }
    }

    /// A pick applies to the merchant. The plain button style keeps the label's own colour.
    private func categoryMenu(_ t: Transaction) -> some View {
        Menu {
            ForEach(store.data.categories) { c in Button(c.name) { store.setCategory([t.id], c.id, always: true) } }
            Divider()
            Menu("Only this row") { ForEach(store.data.categories) { c in Button(c.name) { store.setCategory([t.id], c.id, always: false) } } }
            Button("New category...") { newCategoryFor = t }
        } label: {
            if let c = store.category(t.categoryID) { Label(c.name, systemImage: c.symbol) }
            else { Text("Choose one").foregroundStyle(Theme.clay) }
        }
        .menuStyle(.button).buttonStyle(.plain)
    }
}

struct TransactionForm: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let existing: Transaction?
    @State private var out = true
    @State private var cents: Int?
    @State private var text = ""
    @State private var date = Date.now
    @State private var account: UUID?
    @State private var category: UUID?
    @State private var transfer = false
    @State private var pending = false
    @State private var note = ""

    init(existing: Transaction?) {
        self.existing = existing
        guard let t = existing else { return }
        _out = State(initialValue: t.cents <= 0); _cents = State(initialValue: abs(t.cents)); _text = State(initialValue: t.text)
        _date = State(initialValue: t.date); _account = State(initialValue: t.accountID); _category = State(initialValue: t.categoryID)
        _transfer = State(initialValue: t.isTransfer); _pending = State(initialValue: t.isPending); _note = State(initialValue: t.note)
    }

    var body: some View {
        EditSheet(title: existing == nil ? "Add a transaction" : "Edit transaction", ok: (cents ?? 0) != 0 && account != nil && !text.isEmpty) {
            Picker("Direction", selection: $out) { Text("Money out").tag(true); Text("Money in").tag(false) }.pickerStyle(.segmented)
            MoneyField(title: "Amount (€)", cents: $cents)
            TextField("Description", text: $text)
            DatePicker("Date", selection: $date, displayedComponents: .date)
            Picker("Account", selection: $account) { ForEach(store.data.accounts) { Text($0.name).tag(UUID?.some($0.id)) } }
            Picker("Category", selection: $category) {
                Text("Choose from my rules").tag(UUID?.none)
                ForEach(store.data.categories) { Text($0.name).tag(UUID?.some($0.id)) }
            }
            Toggle("Transfer between my own accounts", isOn: $transfer)
            Toggle("Pending at the bank", isOn: $pending)
            TextField("Note", text: $note)
        } save: {
            guard let c = cents, let a = account else { return }
            store.change { d in
                var t = existing ?? Transaction(accountID: a, date: date, text: text, cents: 0)
                // Booked by hand: remember the pending version, as an import would.
                if t.isPending && !pending { t.wasPending = t.sameRowKey }
                t.pending = pending ? true : nil
                t.accountID = a; t.date = date; t.text = text.hidingLongNumbers; t.cents = out ? -abs(c) : abs(c)
                t.categoryID = category ?? d.category(for: t.text); t.isTransfer = transfer; t.note = note.hidingLongNumbers
                d.transactions.upsert(t)
            }
        }
        .onAppear { if account == nil { account = store.data.accounts.first?.id } }
    }
}
