import MoneyCore
import MoneyUI
import SwiftUI

// MARK: Categories and rules

struct CategoriesScreen: View {
    @EnvironmentObject var store: Store
    @State private var editing: MoneyCore.Category?
    @State private var adding = false
    @State private var deleting: MoneyCore.Category?

    var body: some View {
        Page(title: "Categories") { Button("Add a category") { adding = true }.buttonStyle(.borderedProminent) } content: {
            Text("A rule is a word or name from a bank description. New transactions that contain it get that category.")
                .quiet()
            if store.data.categories.isEmpty {
                Card { EmptyState(title: "No categories yet", text: "Add one, then pick it on your transactions.") }
            }
            ForEach(store.data.categories) { c in
                Card {
                    HStack(spacing: 12) {
                        Image(systemName: c.symbol).frame(width: 22).accessibilityHidden(true)
                        Text(c.name).font(.headline)
                        Text(c.tax.map { "IRS: \($0.rawValue)" } ?? "No IRS sector").quiet()
                        Spacer()
                        Button("Edit") { editing = c }.accessibilityLabel("Edit \(c.name)")
                        Button("Delete") { deleting = c }.accessibilityLabel("Delete \(c.name)")
                    }
                    RuleList(category: c)
                }
            }
        }
        .sheet(isPresented: $adding) { CategoryForm(existing: nil) }
        .sheet(item: $editing) { CategoryForm(existing: $0) }
        .confirmDelete("Delete \(deleting?.name ?? "this category")?", item: $deleting,
                       message: { _ in Text("Its transactions stay, without a category. Its rules are removed.") }) { c in
            store.change { $0.deleteCategory(c.id) }
        }
    }
}

private struct RuleList: View {
    @EnvironmentObject var store: Store
    let category: MoneyCore.Category
    @State private var words = ""

    /// The other category that already has this rule, if any.
    private var owner: MoneyCore.Category? {
        let typed = words.trimmingCharacters(in: .whitespacesAndNewlines).hidingLongNumbers.folded
        guard let r = store.data.rules.first(where: { $0.contains.folded == typed && $0.categoryID != category.id }) else { return nil }
        return store.category(r.categoryID)
    }

    var body: some View {
        let rules = store.data.rules.filter { $0.categoryID == category.id }
        if rules.isEmpty {
            Text("No rules. Add a word from a bank description, or pick this category on a transaction.").quiet()
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(rules) { r in
                    HStack(spacing: 8) {
                        Text(r.contains).lineLimit(1).help(r.contains)
                        Spacer(minLength: 0)
                        Button { store.change { $0.removeRule(r.id) } } label: { Image(systemName: "xmark").quiet() }
                            .buttonStyle(.plain).help("Remove rule").accessibilityLabel("Remove rule \(r.contains)")
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Theme.paper, in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }
        HStack {
            TextField("New rule for \(category.name)", text: $words, prompt: Text("Word or name"))
                .labelsHidden().textFieldStyle(.roundedBorder).frame(maxWidth: 260).onSubmit(add)
                .accessibilityLabel("New rule for \(category.name)")
            Button("Add rule", action: add).disabled(words.folded.isEmpty)
            if let owner { Text("Now in \(owner.name). Adding moves it here.").foregroundStyle(Theme.clay) }
        }
    }

    private func add() {
        guard !words.folded.isEmpty else { return }
        store.change { $0.addRule(words, categoryID: category.id) }
        words = ""
    }
}
