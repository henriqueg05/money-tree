import MoneyCore
import MoneyUI
import SwiftUI

struct ImportSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State private var statement: Statement?
    @State private var account: UUID?
    @State private var error: String?
    @State private var picking = false
    @State private var result: String?
    @State private var keepToday = true
    @State private var details = false

    /// A statement, an account and what the import said can be given, so that snapshots need no file.
    init(statement: Statement? = nil, account: UUID? = nil, result: String? = nil) {
        _statement = State(initialValue: statement)
        _account = State(initialValue: account)
        _result = State(initialValue: result)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Import a statement").font(.title2.weight(.semibold))
            if let result {
                outcome(result)
            } else if statement != nil {
                mapping
            } else {
                Text("In Montepio's online banking, export your movements. If the file is Excel, open it in LibreOffice, Numbers or Excel and save it as CSV.")
                    .quiet().fixedSize(horizontal: false, vertical: true)
                Text("The file is read on this Mac and is not sent anywhere. Delete it from Downloads afterwards, because the bank's file is not encrypted.")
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
        .onAppear { if account == nil { account = store.data.accounts.first?.id } }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .plainText, .tabSeparatedText]) { r in
            guard case .success = r else { return }
            guard let s = readStatement(r) else {
                error = "No table with a date and an amount was found in that file. Check that it is a CSV of movements."
                return
            }
            statement = s
        }
        .sheet(isPresented: $details) { CheckSheet(statement: statement, account: account) }
    }

    /// What the import did, and how the account now compares with the file.
    @ViewBuilder private func outcome(_ result: String) -> some View {
        let check = statement.flatMap { s in account.map { store.data.check(s, account: $0) } }
        Text(result)
        if let a = account.flatMap({ store.account($0) }) {
            let b = store.derived.balance(a.id)
            let booked = b.booked, all = b.all
            Text("\(a.name) now shows \(store.money(booked))\(booked == all ? "" : " at the bank and \(store.money(all)) after pending")."
                 + (check?.hasBalance == true ? "" : " Compare it with your bank."))
                .fixedSize(horizontal: false, vertical: true)
        }
        if let check, let statement {
            Text(checkHeadline(check, store)).font(.headline)
                .foregroundStyle(check.matches ? Theme.ink : Theme.clay).fixedSize(horizontal: false, vertical: true)
            if let note = noBalanceNote(check, statement) {
                Text(note).quiet().fixedSize(horizontal: false, vertical: true)
            }
        }
        if let statement, let account { skippedRows(statement.read(account: account).problems.filter { !$0.stillRead }) }
        HStack {
            if check?.matches == false { Button("See details") { details = true } }
            Spacer()
            Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
        }
    }

    @ViewBuilder private func skippedRows(_ skipped: [Statement.Problem]) -> some View {
        if !skipped.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(skipped.count) \(skipped.count == 1 ? "row was" : "rows were") skipped").foregroundStyle(Theme.clay)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) { ForEach(skipped) { ProblemLine(problem: $0) } }
                }
                .frame(height: min(CGFloat(skipped.count) * 40, 80))
            }
        }
    }

    @ViewBuilder private var mapping: some View {
        let s = statement!
        let read = account.map { s.read(account: $0) } ?? (rows: [], problems: [])
        let found = read.rows.map(\.transaction)
        let older = account.map { store.data.olderRows(in: found, account: $0) } ?? (count: 0, cents: 0)
        ColumnPickers(accountTitle: "Into account", account: $account,
                      statement: Binding(get: { statement ?? s }, set: { statement = $0 }))
        VStack(alignment: .leading, spacing: 6) {
            ForEach(found.prefix(5)) { t in
                HStack {
                    Text(t.date.formatted(.dateTime.day().month().year())).quiet().frame(width: 95, alignment: .leading)
                    Text(t.text).lineLimit(1)
                    if t.isPending { Label("Pending", systemImage: "clock").quiet().fixedSize() }
                    Spacer()
                    // The one place that hiding amounts leaves alone: it is the file being checked before it is imported.
                    Text(store.covered ? MoneyDisplay.hiddenText : Money.format(t.cents, sign: true)).monospacedDigit()
                }
            }
            Text("\(found.count) readable rows").quiet()
        }
        if s.ready { skippedRows(read.problems.filter { !$0.stillRead }) }
        else { Text("Choose the date, description and amount columns.").foregroundStyle(Theme.clay) }
        if older.count > 0 {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(older.count) new \(older.count == 1 ? "row is" : "rows are") from before this account's history begins or from its first day, \(store.money(older.cents, sign: true)) in all.")
                    .fixedSize(horizontal: false, vertical: true)
                Picker("Older rows", selection: $keepToday) {
                    Text("Keep today's balance").tag(true)
                    Text("Keep the starting balance").tag(false)
                }.pickerStyle(.radioGroup).labelsHidden()
                Text(keepToday ? "The starting balance changes, so these older rows do not move today's balance."
                               : "The starting balance stays, so these older rows change today's balance.")
                    .quiet().fixedSize(horizontal: false, vertical: true)
            }
        }
        HStack {
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Import") {
                guard let account else { return }
                var done = Merged()
                store.change { done = $0.merge(found, into: account, keepingTodaysBalance: keepToday) }
                let settled = done.settled == 0 ? "" : " Settled \(done.settled) pending \(done.settled == 1 ? "row" : "rows")."
                result = "Added \(done.added).\(settled) \(found.count - done.added - done.settled) were already here."
            }.keyboardShortcut(.defaultAction).disabled(found.isEmpty)
        }
    }
}
