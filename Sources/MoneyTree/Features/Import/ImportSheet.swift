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
    /// Answers to "Replaced by the bank?", by the id of the charge. The file's rows get new ids on each read.
    @State private var answers: [UUID: ReplacementAnswer] = [:]
    /// Answers to "Same payment?", by the id of the row in the app.
    @State private var same: [UUID: SameAnswer] = [:]

    /// A file to read as soon as the sheet appears, such as one dropped on the window.
    private let file: URL?

    /// A statement, an account and what the import said can be given, so that snapshots need no file.
    init(statement: Statement? = nil, account: UUID? = nil, result: String? = nil, file: URL? = nil) {
        self.file = file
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
                Text("In Montepio's online banking, export your movements. A CSV file is best, and some .xls files work as they are. If yours is an Excel file that cannot be read, save it as CSV first.")
                    .quiet().fixedSize(horizontal: false, vertical: true)
                Text("The file is read on this Mac and is not sent anywhere. Delete it from Downloads afterwards, because the bank's file is not encrypted.")
                    .quiet().fixedSize(horizontal: false, vertical: true)
                if let error { Text(error).foregroundStyle(Theme.clay).fixedSize(horizontal: false, vertical: true) }
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Choose file") { picking = true }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(22).frame(width: 640)
        .onAppear {
            if account == nil { account = store.data.accounts.first?.id }
            if let file, statement == nil, result == nil { load(.success(file)) }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: statementTypes) { r in
            guard case .success = r else { return }
            load(r)
        }
        .sheet(isPresented: $details) { CheckSheet(statement: statement, account: account) }
    }

    private func load(_ picked: Result<URL, Error>) {
        switch readStatement(picked) {
        case .success(let s): statement = s
        case .failure(let f): error = f.message
        }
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
        let asked = account.map { store.data.replacements(in: found, account: $0) } ?? []
        let pairs = account.map { store.data.samePayments(in: found, account: $0) } ?? []
        // Rows of the file that will not be added as they are.
        let notAdded = Set(asked.filter { answers[$0.id] == .swap }.map(\.row.id)
            + pairs.filter { same[$0.id] == .same }.map(\.row.id))
        let older = account.map { store.data.olderRows(in: found.filter { !notAdded.contains($0.id) }, account: $0) }
            ?? (count: 0, cents: 0)
        ColumnPickers(accountTitle: "Into account", account: $account,
                      statement: Binding(get: { statement ?? s }, set: { statement = $0 }))
        VStack(alignment: .leading, spacing: 6) {
            ForEach(found.prefix(5)) { t in
                HStack {
                    Text(t.date.formatted(.dateTime.day().month().year())).quiet().frame(width: 95, alignment: .leading)
                    Text(t.text).lineLimit(1)
                    if t.isPending { Label("Pending", systemImage: "clock").quiet().fixedSize() }
                    Spacer()
                    previewAmount(t.cents)
                }
            }
            Text("\(found.count) readable rows").quiet()
        }
        brokenWarning(found.filter { $0.text.looksBroken }.count)
        if s.ready { skippedRows(read.problems.filter { !$0.stillRead }) }
        else { Text("Choose the date, description and amount columns.").foregroundStyle(Theme.clay) }
        if !pairs.isEmpty { sameQuestions(pairs) }
        if !asked.isEmpty { questions(asked) }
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
                store.change {
                    done = $0.merge(found, into: account, keepingTodaysBalance: keepToday, answers: answers, same: same)
                }
                let settled = done.settled == 0 ? "" : " Settled \(done.settled) pending \(done.settled == 1 ? "row" : "rows")."
                let swapped = done.replaced == 0 ? "" : " Swapped \(done.replaced * 2) rows for \(done.replaced)."
                let held = done.held == 0 ? "" : " \(done.held) could not be changed and \(done.held == 1 ? "was" : "were") not added."
                result = "Added \(done.added).\(settled)\(swapped)\(held) \(found.count - done.added - done.settled - done.replaced - done.held) were already here."
            }.keyboardShortcut(.defaultAction)
                .disabled(found.isEmpty || asked.contains { answers[$0.id] == nil } || pairs.contains { same[$0.id] == nil })
        }
    }

    @ViewBuilder private func brokenWarning(_ count: Int) -> some View {
        if count > 0 {
            Text("\(count) \(count == 1 ? "description has" : "descriptions have") broken characters. Export the statement from the bank again before importing.")
                .foregroundStyle(Theme.clay).fixedSize(horizontal: false, vertical: true)
        }
    }

    // The one place that hiding amounts leaves alone: it is the file being checked before it is imported.
    private func previewAmount(_ cents: Int) -> some View {
        Text(store.covered ? MoneyDisplay.hiddenText : Money.format(cents, sign: true)).monospacedDigit()
    }

    /// Rows of the file that may be rows here under other text. Import waits until each is answered.
    @ViewBuilder private func sameQuestions(_ pairs: [SamePayment]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Same payment?").font(.headline).foregroundStyle(Theme.clay).accessibilityAddTraits(.isHeader)
            Text("Same day and amount as in the app, with another description.")
                .quiet().fixedSize(horizontal: false, vertical: true)
            if pairs.count > 2 {
                ScrollView { LazyVStack(alignment: .leading, spacing: 12) { ForEach(pairs) { sameQuestion($0) } } }
                    .frame(height: 180)
            } else {
                ForEach(pairs) { sameQuestion($0) }
            }
        }
    }

    private func sameQuestion(_ s: SamePayment) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            questionRow(s.here, "In the app")
            questionRow(s.row, "In this file")
            Picker("Same payment?", selection: Binding(get: { same[s.id] }, set: { same[s.id] = $0 })) {
                Text("Same").tag(SameAnswer?.some(.same))
                Text("Two payments").tag(SameAnswer?.some(.two))
            }.pickerStyle(.radioGroup).horizontalRadioGroupLayout().labelsHidden()
        }
    }

    private func questionRow(_ t: Transaction, _ place: String) -> some View {
        HStack {
            Text(t.date.formatted(.dateTime.day().month().year())).quiet().frame(width: 95, alignment: .leading)
            Text(t.text).lineLimit(1)
            Spacer()
            Text(place).quiet().fixedSize()
            previewAmount(t.cents).frame(width: 90, alignment: .trailing)
        }
    }

    /// Rows of the file that may replace two rows here. Import waits until each is answered.
    @ViewBuilder private func questions(_ asked: [Replacement]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Replaced by the bank?").font(.headline).foregroundStyle(Theme.clay).accessibilityAddTraits(.isHeader)
            Text("This file has one payment where the app has a payment and a return.")
                .quiet().fixedSize(horizontal: false, vertical: true)
            if asked.count > 2 {
                ScrollView { LazyVStack(alignment: .leading, spacing: 12) { ForEach(asked) { question($0) } } }
                    .frame(height: 220)
            } else {
                ForEach(asked) { question($0) }
            }
        }
    }

    private func question(_ r: Replacement) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            questionRow(r.charge, "In the app")
            questionRow(r.refund, "In the app")
            questionRow(r.row, "In this file")
            Picker("Replaced by the bank?", selection: Binding(get: { answers[r.id] }, set: { answers[r.id] = $0 })) {
                Text("Swap the two for the one").tag(ReplacementAnswer?.some(.swap))
                Text("Keep all three").tag(ReplacementAnswer?.some(.keepAll))
            }.pickerStyle(.radioGroup).horizontalRadioGroupLayout().labelsHidden()
        }
    }
}
