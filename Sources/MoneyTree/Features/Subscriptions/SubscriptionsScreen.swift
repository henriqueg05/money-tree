import MoneyCore
import MoneyUI
import SwiftUI

struct SubscriptionsScreen: View {
    @EnvironmentObject var store: Store
    @State private var editing: CostDraft?
    @State private var subscribing: CostDraft?
    @State private var deleting: RegularCost?
    @State private var cancelling: CancelDraft?
    @State private var showsCancelled: Bool

    init(showsCancelled: Bool = false) { _showsCancelled = State(initialValue: showsCancelled) }

    var body: some View {
        let data = store.data
        let book = data.costBook(pending: true)
        let items = data.regularItems().sorted { (date($0, book), $0.name) < (date($1, book), $1.name) }
        let listed = items.filter { $0.cancelled == nil }
        let gone = items.filter { $0.cancelled != nil }.sorted { ($1.cancelled!, $0.name) < ($0.cancelled!, $1.name) }
        Page(title: "Subscriptions and bills") {
            Menu("Add") {
                Button("Subscription") { subscribing = CostDraft() }
                Button("Other cost") { editing = CostDraft() }
            }
            .fixedSize()
        } content: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Amount(items.reduce(0) { $0 + $1.myMonthlyCents() }).font(Theme.figureTotal)
                    Text("a month, your part").quiet()
                }
                if data.familyCoversMonthlyCents > 0 {
                    Text("Your family covers \(store.money(data.familyCoversMonthlyCents)) a month.").quiet()
                }
            }
            if items.isEmpty {
                Card {
                    EmptyState(title: "Nothing regular yet", text: "Add what you have to pay again and again. Subscriptions also appear once you label a payment Subscriptions, or on their own after a merchant charges a similar amount at a steady interval.")
                }
            }
            group("Monthly", listed.filter { !$0.isAnnual }, book)
            group("Annual", listed.filter(\.isAnnual), book)
            suggestions
            cancelledGroup(gone, book)
        }
        .sheet(item: $editing) { CostForm(draft: $0) }
        .sheet(item: $subscribing) { SubscriptionForm(draft: $0) }
        .sheet(item: $cancelling) { CancelSheet(draft: $0) }
        .confirmDelete("Delete this cost?", item: $deleting, message: { Text($0.name) }) { cost in
            store.change { _ = $0.removeCost(cost.id) }
        }
    }

    private func date(_ item: RegularItem, _ book: CostBook) -> Date {
        switch item {
        case .cost(let c): book.nextDue(c)
        case .subscription(let s): s.active ? s.next : .distantFuture
        }
    }

    @ViewBuilder private func group(_ title: String, _ items: [RegularItem], _ book: CostBook) -> some View {
        if !items.isEmpty {
            Card(title: title) {
                ForEach(items) { item in
                    switch item {
                    case .cost(let c): costRow(c, book)
                    case .subscription(let s): subscriptionRow(s)
                    }
                    if item.id != items.last?.id { Divider() }
                }
            }
        }
    }

    // MARK: Cancelled

    /// Folded until asked for. A cost with a date still owed from before says so on the closed group.
    @ViewBuilder private func cancelledGroup(_ items: [RegularItem], _ book: CostBook) -> some View {
        if !items.isEmpty {
            let owed = items.filter { if case .cost(let c) = $0 { book.isOverdue(c) } else { false } }.count
            Card {
                Button { showsCancelled.toggle() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: showsCancelled ? "chevron.down" : "chevron.right").quiet().frame(width: 12)
                        Text("Cancelled (\(items.count))").font(.headline).foregroundStyle(Theme.ink)
                        if owed > 0 { Text("\(owed) still to pay").foregroundStyle(Theme.clay) }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(showsCancelled ? "Open" : "Folded")
                if showsCancelled {
                    ForEach(items) { item in
                        switch item {
                        case .cost(let c): cancelledCost(c, book)
                        case .subscription(let s): cancelledSubscription(s)
                        }
                        if item.id != items.last?.id { Divider() }
                    }
                }
            }
        }
    }

    private func cancelledDetail(_ date: Date, paidUntil: Date?) -> String {
        var text = date > .now ? "Cancelled from \(day(date)), counted until then" : "Cancelled on \(day(date))"
        if let paidUntil { text += ". Paid until \(day(paidUntil))" }
        return text
    }

    private func yearly(_ cents: Int) -> some View {
        HStack(spacing: 4) {
            Amount(cents).monospacedDigit()
            Text("a year").quiet()
        }
        .frame(minWidth: 140, alignment: .trailing)
    }

    private func cancelledCost(_ c: RegularCost, _ book: CostBook) -> some View {
        ListRow(title: c.name, detail: cancelledDetail(c.cancelledDate!, paidUntil: c.paidUntil)) {
            if book.owes(c) {
                let next = book.nextDue(c)
                if book.isOverdue(c) {
                    Label("Overdue since \(day(next, monthOnly: c.monthOnly == true))", systemImage: "exclamationmark.circle")
                        .foregroundStyle(Theme.clay)
                }
                if c.isDue(next) {
                    Button("Mark paid") { store.change { _ = $0.markCostPaid(c.id) } }
                }
            }
            yearly(c.cents * 12 / c.interval)
            Button("Active again") { store.change { _ = $0.reactivateCost(c.id) } }
        }
    }

    private func cancelledSubscription(_ s: Subscription) -> some View {
        ListRow(title: s.name, detail: cancelledDetail(s.cancelled!, paidUntil: store.data.cancellation(of: s.key)?.paidUntil)) {
            yearly(s.yearlyCents)
            Button("Active again") { store.change { _ = $0.keepSubscription(s.key) } }
        }
    }

    // MARK: Rows

    private func day(_ date: Date, monthOnly: Bool = false) -> String {
        let thisYear = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
        var style = Date.FormatStyle.dateTime.month(.wide)
        if !monthOnly { style = style.day() }
        if !thisYear { style = style.year() }
        return date.formatted(style)
    }

    private func amount(_ cents: Int) -> some View {
        Amount(cents).monospacedDigit().frame(minWidth: 100, alignment: .trailing)
    }

    private func costRow(_ c: RegularCost, _ book: CostBook) -> some View {
        let next = book.nextDue(c)
        let monthOnly = c.monthOnly == true
        var detail = [c.interval == 1 ? "Every month" : c.interval == 12 ? "Every year" : "Every \(c.interval) months",
                      (monthOnly ? "due in " : "due ") + day(next, monthOnly: monthOnly)]
        if let category = store.category(c.categoryID) { detail.append(category.name) }
        detail.append(c.importance.rawValue)
        return VStack(alignment: .leading, spacing: 4) {
            ListRow(title: c.name, detail: detail.joined(separator: ", ")) {
                if book.isOverdue(c) {
                    Label("Overdue since \(day(next, monthOnly: monthOnly))", systemImage: "exclamationmark.circle")
                        .foregroundStyle(Theme.clay)
                }
                if c.isDue(next) {
                    Button("Mark paid") { store.change { _ = $0.markCostPaid(c.id) } }
                }
                amount(c.cents)
                Button("Edit") { editing = CostDraft(c, due: next) }
                Button("Mark as cancelled") { cancelling = CancelDraft(name: c.name, costID: c.id) }
                Button { deleting = c } label: { Image(systemName: "trash") }.accessibilityLabel("Delete \(c.name)")
            }
            switch c.paidBy {
            case .family: Text("Your family pays this. It counts as zero for you.").quiet()
            case .shared: Text("Shared. Your part is \(store.money(c.myCents)).").quiet()
            case .me: EmptyView()
            }
            if c.interval > 1 && c.myCents > 0 { Text(setAside(c, book, next)).quiet() }
            if let real = book.amountQuestion(c) {
                HStack(spacing: 8) {
                    Text("The real payment was \(store.money(real)). Update the amount?").foregroundStyle(Theme.clay)
                    Button("Yes") { store.change { _ = $0.saveCost(c.taking(real)) } }
                    Button("No") {
                        var kept = c
                        kept.keptCents = real
                        store.change { _ = $0.saveCost(kept) }
                    }
                }
            }
        }
    }

    /// In the first cycle, what is missing over the months left; after that, the amount over its months.
    private func setAside(_ c: RegularCost, _ book: CostBook, _ next: Date) -> String {
        let cal = Calendar.current
        let later = store.money(book.laterParts(c).first ?? 0)
        let first = cal.isDate(next, equalTo: c.next, toGranularity: .month)
            && (cal.dateInterval(of: .month, for: .now)!.start <= c.next)
        let plan = first
            ? "Set aside \(store.money(book.firstCycleParts(c).first ?? 0)) a month until \(day(next, monthOnly: true)), then \(later) a month."
            : "Set aside \(later) a month."
        return "\(plan) Should be put by already: \(store.money(book.shouldBePutBy(c, asOf: .now)))."
    }

    @ViewBuilder private func subscriptionRow(_ s: Subscription) -> some View {
        if s.active {
            ListRow(title: s.name, detail: "\(s.period), next around \(day(s.next))" + (s.assumed ? ". Interval assumed" : "")) {
                if s.priceRise {
                    Label("Up from \(store.money(s.previousCents))", systemImage: "arrow.up.right").foregroundStyle(Theme.clay)
                }
                if s.assumed || s.chosen { intervalPicker(s) }
                amount(s.cents)
                Button("Edit") { editing = CostDraft(s, categoryID: category(of: s.key)) }
                Button("Not regular") { store.change { $0.markNotRegular(s.key) } }
                Button("Mark as cancelled") { cancelling = CancelDraft(name: s.name, key: s.key) }
            }
        } else {
            ListRow(title: s.name, detail: s.period) {
                Label("No charge since \(day(s.last))", systemImage: "exclamationmark.circle").foregroundStyle(Theme.clay)
                if s.assumed || s.chosen { intervalPicker(s) }
                amount(s.cents)
                Button("Still active") { store.change { _ = $0.keepSubscription(s.key) } }
                Button("Cancelled") { cancelling = CancelDraft(name: s.name, key: s.key) }
            }
        }
    }

    private func intervalPicker(_ s: Subscription) -> some View {
        let months = s.days < 40 ? 1 : s.days < 100 ? 3 : s.days < 200 ? 6 : 12
        return Picker("Interval of \(s.name)", selection: Binding(get: { months }, set: { new in
            store.change { _ = $0.setSubscriptionMonths(s.key, new) }
        })) {
            Text("Monthly").tag(1)
            Text("Every 3 months").tag(3)
            Text("Every 6 months").tag(6)
            Text("Yearly").tag(12)
        }
        .labelsHidden()
        .fixedSize()
    }

    /// The category of the merchant's latest payment.
    private func category(of key: String) -> UUID? {
        store.data.transactions.filter { $0.cents < 0 && !$0.isTransfer && $0.text.merchantKey == key }
            .max { $0.date < $1.date }?.categoryID
    }

    // MARK: Suggestions

    @ViewBuilder private var suggestions: some View {
        let found = store.data.costSuggestions()
        let canFind = store.data.canFindAnnualCosts()
        let ideas = store.data.annualCostIdeas()
        let held = store.data.notRegular()
        if !found.isEmpty || !canFind || !held.isEmpty {
            Card(title: "Suggestions") {
                ForEach(held) { s in
                    ListRow(title: s.name, detail: "Labelled Subscriptions, marked Not regular") {
                        amount(s.cents)
                        Button("Bring back") { store.change { $0.bringBackSubscription(s.key) } }
                    }
                }
                if !found.isEmpty { Text("These count for nothing until you add them.").quiet() }
                ForEach(found) { s in
                    ListRow(title: s.name, detail: "\(s.everyMonths == 1 ? "Monthly" : "Yearly"), next around \(day(s.next))") {
                        amount(s.cents)
                        Button("Add") { editing = CostDraft(s, categoryID: category(of: s.key)) }
                        Button("Dismiss") { store.change { _ = $0.dismissCostSuggestion(s.key) } }
                    }
                }
                if !canFind {
                    Text("Annual costs cannot be found yet: that takes 13 months of transactions.").quiet()
                    if !ideas.isEmpty {
                        HStack(spacing: 8) {
                            ForEach(ideas, id: \.self) { idea in
                                Button(idea) { editing = CostDraft(name: idea, everyMonths: 12, monthOnly: true) }
                            }
                        }
                    }
                }
            }
        }
    }
}
