import MoneyCore
import MoneyUI
import SwiftUI

struct TransactionsScreen: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var shell: Shell
    @FocusState private var searching: Bool
    @State private var filters: TransactionFilters
    @State private var selection: Set<UUID>
    @State private var editing: Transaction?
    @Environment(\.barRoom) private var barRoom
    @State private var confirmingDelete = false
    @State private var newCategoryFor: Transaction?
    @State private var renaming: Transaction?
    @State private var subscribing: Transaction?
    @State private var showsAccount = true
    @State private var items = Items()

    init(filters: TransactionFilters = TransactionFilters(), selection: Set<UUID> = []) {
        _filters = State(initialValue: filters)
        _selection = State(initialValue: selection)
    }

    var body: some View {
        let shown = store.derived.shown(filters.query())
        // A row that is filtered away is not selected, so that nothing is done to a row that is not on screen.
        let picked = selection.isEmpty ? [] : selection.intersection(shown.ids)
        VStack(spacing: 0) {
            header
            if store.data.accounts.isEmpty {
                EmptyState(title: "No accounts yet", text: "Add an account first. Transactions belong to one.")
                Spacer()
            } else {
                // The table and its total stay on solid paper; the panel floats beside them.
                VStack(spacing: 0) {
                    filterRow(shown).background(Theme.paper)
                    HStack(spacing: 0) {
                        Group {
                            if store.data.transactions.isEmpty {
                                empty(EmptyState(title: "No transactions yet", text: "Add one, or import a statement."))
                            } else if shown.rows.isEmpty {
                                empty(VStack(alignment: .leading) {
                                    EmptyState(title: "Nothing matches", text: "No transaction fits the filters and the search.")
                                    Button("Clear") { filters = TransactionFilters() }
                                })
                            } else {
                                list(shown)
                            }
                        }
                        .background(Theme.paper)
                        if !picked.isEmpty {
                            TransactionPanel(picked: picked, close: { selection = [] }, edit: { editing = $0 },
                                             rename: { renaming = $0 }, newCategory: { newCategoryFor = $0 })
                                // It ends above the floating bar, so that glass never lies on glass.
                                .padding([.top, .trailing], Theme.panelInset)
                                .padding(.bottom, max(Theme.panelInset, barRoom))
                        }
                    }
                }
            }
        }
        .onChange(of: shell.transactionsRequest, initial: true) {
            guard let request = shell.takeTransactionsRequest() else { return }
            filters = TransactionFilters(request)
            selection = []
        }
        .onChange(of: shell.findRequested, initial: true) {
            // After this pass, so that a field just made can take the keyboard.
            if shell.takeFind() { DispatchQueue.main.async { searching = true } }
        }
        .onChange(of: shown.stamp) { if !selection.isEmpty { selection.formIntersection(shown.ids) } }
        .sheet(item: $editing) { TransactionForm(existing: $0) }
        .sheet(item: $newCategoryFor) { CategoryForm(existing: nil, row: $0) }
        .sheet(item: $renaming) { RenameForm(row: $0) }
        .sheet(item: $subscribing) { Features.subscriptionSheet(for: $0) }
        .confirmDelete("Delete \(picked.count) transaction\(picked.count == 1 ? "" : "s")?", isPresented: $confirmingDelete) {
            store.change { d in d.transactions.removeAll { picked.contains($0.id) } }
            selection = []
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("Transactions").font(Theme.pageTitle).fixedSize()
            TextField("Search", text: $filters.search, prompt: Text("Search descriptions and notes"))
                .labelsHidden().textFieldStyle(.roundedBorder).frame(maxWidth: 280).accessibilityLabel("Search")
                .disabled(store.data.accounts.isEmpty)
                .focused($searching)
            Spacer(minLength: 0)
            if filters.category == .missing, store.derived.waitingMerchants > 0 {
                Button("Suggest labels for all (\(store.derived.waitingMerchants))") { shell.showLabelSuggestions() }
            }
        }
        .padding([.horizontal, .top], Theme.pageInset).padding(.bottom, 14)
    }

    private func filterRow(_ shown: Derived.Shown) -> some View {
        HStack(spacing: 8) {
            // While one month is asked for, it stands where the period does, with no period picked.
            Picker("Period", selection: Binding(get: { filters.month == nil ? filters.period : nil },
                                                set: { if let p = $0 { filters.period = p; filters.month = nil } })) {
                if let month = filters.month {
                    Text(month.formatted(.dateTime.month(.abbreviated).year())).tag(TransactionPeriod?.none)
                }
                ForEach(TransactionPeriod.allCases) { Text($0.rawValue).tag(TransactionPeriod?.some($0)) }
            }.labelsHidden().frame(width: 124).accessibilityLabel("Period")
            Picker("Account", selection: $filters.account) {
                Text("All accounts").tag(UUID?.none)
                ForEach(store.data.accounts) { Text($0.name).tag(UUID?.some($0.id)) }
            }.labelsHidden().frame(width: 112).accessibilityLabel("Account")
            Picker("Category", selection: $filters.category) {
                Text("All categories").tag(Derived.CategoryPick.any)
                Text("No category").tag(Derived.CategoryPick.missing)
                ForEach(store.data.categories) { Text($0.name).tag(Derived.CategoryPick.one($0.id)) }
            }.labelsHidden().frame(width: 124).accessibilityLabel("Category")
            Toggle("Pending", isOn: $filters.onlyPending).fixedSize().accessibilityLabel("Pending only")
            HStack(spacing: 4) {
                amountField("From €", $filters.from, "Amount from")
                Text("to").quiet()
                amountField("To €", $filters.to, "Amount to")
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 1) {
                Amount(shown.cents, sign: true).font(.headline).monospacedDigit().lineLimit(1)
                    .accessibilityLabel("Total shown")
                    .accessibilityValue(store.money(shown.cents, sign: true))
                HStack(spacing: 8) {
                    Text("\(shown.rows.count) shown").quiet().lineLimit(1)
                    if filters.isOn {
                        Button("Clear") { filters = TransactionFilters() }.buttonStyle(.plain).foregroundStyle(Theme.leaf)
                            .accessibilityLabel("Clear filters and search")
                    }
                }
                .font(.caption)
            }
            .fixedSize()
        }
        .padding(.horizontal, Theme.pageInset).padding(.bottom, 10)
    }

    private func amountField(_ prompt: String, _ text: Binding<String>, _ label: String) -> some View {
        TextField(label, text: text, prompt: Text(prompt))
            .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 60)
            .opacity(store.covered ? 0 : 1)
            .accessibilityLabel(label)
    }

    private func empty(_ content: some View) -> some View {
        content.padding(.horizontal, Theme.pageInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// One line of the list. Headings are rows of their own, not section headers, so none stays
    /// pinned over the rows of another day.
    private enum Item: Identifiable {
        case heading(Derived.Day)
        /// `dated` for the only payment of its day, which has no heading and shows the date itself.
        case payment(Transaction, dated: Bool)

        enum ID: Hashable { case day(Date), payment(UUID) }
        var id: ID {
            switch self {
            case .heading(let day): .day(day.id)
            case .payment(let t, _): .payment(t.id)
            }
        }
    }

    /// Kept until the rows change, so that selecting one does not walk them all again.
    private final class Items {
        private var stamp: UUID?
        private var items: [Item] = []
        func of(_ shown: Derived.Shown) -> [Item] {
            if stamp == shown.stamp { return items }
            stamp = shown.stamp
            items = []
            items.reserveCapacity(shown.rows.count + shown.days.count)
            for day in shown.days {
                let alone = day.rows.count == 1
                if !alone { items.append(.heading(day)) }
                for t in day.rows { items.append(.payment(t, dated: alone)) }
            }
            return items
        }
    }

    private static let rowHeight: CGFloat = 34
    private static let headingHeight: CGFloat = 26
    private static let lineInsets = EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8)

    private func list(_ shown: Derived.Shown) -> some View {
        List(selection: $selection) {
            ForEach(items.of(shown)) { item in
                switch item {
                case .heading(let day):
                    heading(day)
                        .listRowInsets(Self.lineInsets).listRowSeparator(.hidden).selectionDisabled()
                case .payment(let t, let dated):
                    row(t, dated: dated)
                        .listRowInsets(Self.lineInsets).listRowSeparator(.hidden).tag(t.id)
                }
            }
            if barRoom > 0 {
                Spacer().frame(height: barRoom)
                    .listRowSeparator(.hidden).selectionDisabled().accessibilityHidden(true)
            }
        }
        .listStyle(.inset)
        .environment(\.defaultMinListRowHeight, Self.headingHeight)
        // Measured once here: a row that tries both layouts is drawn twice.
        .onGeometryChange(for: Bool.self) { $0.size.width >= Self.widthForAccount } action: { showsAccount = $0 }
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: UUID.self) { ids in
            if !ids.isEmpty {
                Menu("Set category") { ForEach(store.data.categories) { c in Button(c.name) { store.setCategory(ids, c.id, always: false) } } }
                Menu("Always use for this merchant") { ForEach(store.data.categories) { c in Button(c.name) { store.setCategory(ids, c.id, always: true) } } }
                Button("Transfer on or off") {
                    store.change { d in for i in d.transactions.indices where ids.contains(d.transactions[i].id) { d.transactions[i].isTransfer.toggle() } }
                }
                if ids.count == 1, let t = ids.first.flatMap({ store.transaction($0) }) {
                    Button("Rename merchant...") { renaming = t }
                    if t.cents < 0 && !t.isTransfer { Button("Add to subscriptions") { subscribing = t } }
                }
                Divider()
                Button("Delete", role: .destructive) { selection = ids; confirmingDelete = true }
            }
        }
    }

    private func heading(_ day: Derived.Day) -> some View {
        HStack {
            Text(day.id.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year()))
            Spacer()
            Amount(day.cents, sign: true).monospacedDigit()
        }
        .quiet()
        .frame(height: Self.headingHeight)
        .accessibilityElement(children: .combine)
        .showsMoney(store) // a list row is hosted on its own
    }

    /// The columns and their spacing, and what the list keeps at the sides of a row.
    private static let widthForAccount: CGFloat = 583 + 66

    /// The account is left out when the list is too narrow for it, as beside the panel in a small window.
    private func row(_ t: Transaction, dated: Bool) -> some View {
        HStack(spacing: 8) {
            // Clear where the heading says the date, so that the row still says it aloud.
            Text(t.date.formatted(.dateTime.day().month(.abbreviated).year()))
                .font(.callout).monospacedDigit().lineLimit(1)
                .foregroundStyle(dated ? Theme.soft : .clear)
                .frame(width: 76, alignment: .leading)
            VStack(alignment: .leading, spacing: 0) {
                Text(store.derived.name(t.text)).lineLimit(1).minimumScaleFactor(0.85).help(t.text)
                marks(t)
            }
            .frame(minWidth: 125, idealWidth: 160, maxWidth: .infinity, alignment: .leading)
            Group {
                if t.isTransfer { Label("Transfer", systemImage: "arrow.left.arrow.right").quiet() }
                else { CategoryMenu(row: t) { newCategoryFor = t } }
            }
            .lineLimit(1)
            .frame(width: 115, alignment: .leading)
            if showsAccount {
                Text(store.account(t.accountID)?.name ?? "").quiet().lineLimit(1).frame(width: 110, alignment: .leading)
            }
            Amount(t.cents, sign: true).monospacedDigit().lineLimit(1)
                .foregroundStyle(t.isTransfer ? Theme.soft : t.cents > 0 ? Theme.green : Theme.ink)
                .frame(width: 90, alignment: .trailing)
        }
        .frame(height: Self.rowHeight)
        .showsMoney(store) // a list row is hosted on its own
    }

    @ViewBuilder private func marks(_ t: Transaction) -> some View {
        let link = store.derived.returns[t.id]
        if t.isPending || link != nil {
            HStack(spacing: 10) {
                if t.isPending { PendingMark(row: t) }
                if let link {
                    Label(store.returnText(link, row: t.id), systemImage: "link").quiet().lineLimit(1)
                    .help(store.returnText(link, row: t.id))
                }
            }
            .font(.caption)
        }
    }
}

struct PendingMark: View {
    let row: Transaction
    var body: some View {
        let stale = row.isStale()
        Label(stale ? "Still pending?" : "Pending", systemImage: "clock")
            .foregroundStyle(stale ? Theme.clay : Theme.soft).fixedSize()
    }
}

extension Store {
    func returnText(_ link: PartialReturn, row: UUID) -> String {
        let paid = link.charge == row
        var on = ""
        if let own = transaction(row), let other = transaction(paid ? link.refund : link.charge),
           !Calendar.current.isDate(own.date, inSameDayAs: other.date) {
            on = " on \(other.date.formatted(.dateTime.day().month()))"
        }
        if link.costCents == 0 { return paid ? "Returned in full\(on)" : "Money back for a payment\(on)" }
        return paid ? "\(money(link.returnedCents)) returned\(on), cost \(money(link.costCents))"
                    : "Part of a payment\(on), cost \(money(link.costCents))"
    }
}

/// A pick applies to the merchant. The plain button style keeps the label's own colour.
struct CategoryMenu: View {
    @EnvironmentObject var store: Store
    let row: Transaction
    let newCategory: () -> Void

    var body: some View {
        Menu {
            ForEach(store.data.categories) { c in Button(c.name) { store.setCategory([row.id], c.id, always: true) } }
            Divider()
            Menu("Only this row") { ForEach(store.data.categories) { c in Button(c.name) { store.setCategory([row.id], c.id, always: false) } } }
            Button("New category...", action: newCategory)
        } label: {
            if let c = store.category(row.categoryID) { Label(c.name, systemImage: c.symbol) }
            else { Text("Choose one").foregroundStyle(Theme.clay) }
        }
        .menuStyle(.button).buttonStyle(.plain)
        .accessibilityHint("Choose a category")
    }
}

struct RenameForm: View {
    @EnvironmentObject var store: Store
    let row: Transaction
    @State private var name = ""

    var body: some View {
        EditSheet(title: "Rename merchant", ok: true) {
            TextField("Name", text: $name)
            Text("The bank's text: \(row.text)").quiet()
            Text("All rows from this merchant show this name. Leave it empty to use the bank's.").quiet()
        } save: {
            store.renameMerchant(of: row.text, to: name)
        }
        .onAppear { name = store.derived.name(row.text) }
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
                t.setPending(pending)
                t.accountID = a; t.date = date; t.text = text.hidingLongNumbers; t.cents = out ? -abs(c) : abs(c)
                t.categoryID = category ?? d.category(for: t.text); t.isTransfer = transfer; t.note = note.hidingLongNumbers
                d.transactions.upsert(t)
            }
        }
        .onAppear { if account == nil { account = store.data.accounts.first?.id } }
    }
}
