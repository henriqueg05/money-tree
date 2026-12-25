import MoneyCore
import MoneyUI
import SwiftUI
import UniformTypeIdentifiers

/// Choosing Revolut's trading statement, seeing what it would add, and adding it.
struct RevolutSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State private var statement: RevolutStatement?
    @State private var pickColumns = false
    @State private var picking = false
    @State private var error: String?
    @State private var result: String?

    /// A statement can be given, so that snapshots need no file.
    init(statement: RevolutStatement? = nil) {
        _statement = State(initialValue: statement)
        _pickColumns = State(initialValue: statement.map { !$0.ready } ?? false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Import from Revolut").font(.title2.weight(.semibold))
            if let result {
                Text(result).fixedSize(horizontal: false, vertical: true)
                HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
            } else if let statement {
                preview(statement)
            } else {
                Text("In Revolut, export the statement of your trading account as CSV.").quiet()
                Text("The file is read on this Mac and is not sent anywhere. Delete it from Downloads afterwards, because it is not encrypted.")
                    .quiet().fixedSize(horizontal: false, vertical: true)
                if let error { Text(error).foregroundStyle(Theme.clay) }
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Choose file") { picking = true }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(22).frame(width: 640)
        .background(Theme.paper)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .plainText, .tabSeparatedText]) { load($0) }
    }

    private func load(_ picked: Result<URL, Error>) {
        guard case .success(let url) = picked else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let read = RevolutStatement(data) else {
            error = "No table was found in that file. Choose the CSV statement."
            return
        }
        statement = read
        pickColumns = !read.ready
        error = nil
    }

    // MARK: Preview

    @ViewBuilder private func preview(_ s: RevolutStatement) -> some View {
        let found = store.data.previewRevolut(s)
        if pickColumns { columns(s) }
        if !s.ready {
            Text("Choose the date, ticker, type, quantity, total and currency columns.").foregroundStyle(Theme.clay)
        } else {
            Text(summary(found)).fixedSize(horizontal: false, vertical: true)
            if !found.items.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(found.items, id: \.line) { row($0) }
                    }
                }
                .frame(height: min(CGFloat(found.items.count) * 24, 220))
            }
            left(found)
        }
        HStack {
            if !pickColumns { Button("Columns") { pickColumns = true } }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Import") { add(s) }.keyboardShortcut(.defaultAction).disabled(found.items.isEmpty)
        }
    }

    private func summary(_ found: RevolutImport) -> String {
        var parts = ["\(found.items.count) new \(found.items.count == 1 ? "row" : "rows")"]
        if found.newHoldings > 0 { parts.append("\(found.newHoldings) new \(found.newHoldings == 1 ? "holding" : "holdings")") }
        parts.append("\(found.duplicates) already here")
        if found.ignored > 0 { parts.append("\(found.ignored) cash \(found.ignored == 1 ? "row" : "rows") ignored") }
        return parts.joined(separator: " · ")
    }

    private func row(_ item: RevolutImport.Item) -> some View {
        HStack {
            Text(dayText(item.day)).quiet().frame(width: 95, alignment: .leading)
            Text(kindName(item.kind)).frame(width: 70, alignment: .leading)
            Text(item.ticker + (item.newHolding ? " (new)" : "")).lineLimit(1)
            Spacer()
            // The one place besides the bank's preview that hiding amounts leaves alone: it is the file being checked.
            if let ratio = item.ratio {
                Text("\(ratio.formatted()) for each one").quiet()
            } else {
                if let units = item.units {
                    Text(store.covered ? "••••" : "\(units.formatted()) \(units == 1 ? "unit" : "units")").quiet().monospacedDigit()
                }
                Text(store.covered ? MoneyDisplay.hiddenText : Money.format(item.euroCents))
                    .monospacedDigit().frame(width: 100, alignment: .trailing)
            }
        }
    }

    private func kindName(_ kind: RevolutImport.Kind) -> String {
        switch kind {
        case .purchase: "Bought"
        case .sale: "Sold"
        case .dividend: "Dividend"
        case .fee: "Fee"
        case .split: "Split"
        }
    }

    /// What will not be imported, and why.
    @ViewBuilder private func left(_ found: RevolutImport) -> some View {
        if !found.unknownKinds.isEmpty {
            Text("Kinds not imported: " + found.unknownKinds.keys.sorted().map { "\($0) (\(found.unknownKinds[$0]!))" }.joined(separator: ", "))
                .foregroundStyle(Theme.clay).fixedSize(horizontal: false, vertical: true)
        }
        if !found.problems.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(found.problems.count) \(found.problems.count == 1 ? "row was" : "rows were") skipped").foregroundStyle(Theme.clay)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(found.problems, id: \.line) { p in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Line \(p.line): \(p.reason.message)")
                                if !store.amountsHidden { Text(p.text).quiet().lineLimit(1) }
                            }
                        }
                    }
                }
                .frame(height: min(CGFloat(found.problems.count) * 42, 90))
            }
        }
    }

    private func columns(_ s: RevolutStatement) -> some View {
        let all: [(String, WritableKeyPath<RevolutStatement, Int?>)] = [
            ("Date", \.dateCol), ("Ticker", \.tickerCol), ("Type", \.typeCol), ("Quantity", \.quantityCol),
            ("Price per share", \.priceCol), ("Total amount", \.totalCol), ("Currency", \.currencyCol), ("FX rate", \.rateCol),
        ]
        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
            ForEach(all, id: \.0) { name, path in
                Picker(name, selection: Binding(get: { statement?[keyPath: path] ?? s[keyPath: path] },
                                                set: { statement?[keyPath: path] = $0 })) {
                    Text("None").tag(Int?.none)
                    ForEach(Array(s.header.enumerated()), id: \.offset) { Text($0.element).tag(Int?.some($0.offset)) }
                }
            }
        }
    }

    private func add(_ s: RevolutStatement) {
        var imported: RevolutImport?
        store.change { imported = $0.importRevolut(s) }
        guard let done = imported else { return }
        let skipped = done.problems.isEmpty ? "" : " \(done.problems.count) \(done.problems.count == 1 ? "row was" : "rows were") skipped."
        result = "Added \(done.items.count). \(done.duplicates) were already here.\(skipped)"
    }
}
