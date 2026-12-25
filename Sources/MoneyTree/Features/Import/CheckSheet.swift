import MoneyCore
import MoneyUI
import SwiftUI
import UniformTypeIdentifiers

// Checking an account against a statement. Looking changes nothing; every change is asked for.

private func day(_ d: Date) -> String { d.formatted(.dateTime.day().month().year()) }

/// The names a statement may have. What is in the file decides how it is read.
let statementTypes: [UTType] = [.commaSeparatedText, .plainText, .tabSeparatedText, .html]
    + ["xls", "xlsx"].compactMap { UTType(filenameExtension: $0) }

/// Why a file gave no statement, in words for the person.
struct StatementFailure: Error {
    let message: String
    static let excel = StatementFailure(message:
        "This is an Excel file. Open it in Numbers, Excel or LibreOffice and save it as CSV, then choose that file.")
    static let noTable = StatementFailure(message:
        "No table with a date and an amount was found in that file. Check that it is a file of movements.")
}

/// The statement in the picked file, or why there is none.
func readStatement(_ picked: Result<URL, Error>) -> Result<Statement, StatementFailure> {
    guard case .success(let url) = picked else { return .failure(.noTable) }
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    guard let data = try? Data(contentsOf: url) else { return .failure(.noTable) }
    if Statement.isExcel(data) { return .failure(.excel) }
    return Statement(data).map { .success($0) } ?? .failure(.noTable)
}

/// The one line that says how the app and the statement compare.
@MainActor func checkHeadline(_ c: StatementCheck, _ store: Store, source: String = "statement") -> String {
    guard c.first != nil, let last = c.last else { return "No booked rows were read." }
    if c.matches { return c.hasBalance ? "Matches the \(source)" : "Every row matches" }
    if let d = c.endDiff, d != 0 {
        return "The app is \(store.money(abs(d))) \(d > 0 ? "higher" : "lower") than the \(source) on \(day(last))."
    }
    return c.hasBalance ? "The balance on \(day(last)) agrees, but some things need a look." : "Some rows need a look."
}

/// Why only the rows were compared, when that is so.
func noBalanceNote(_ c: StatementCheck, _ s: Statement) -> String? {
    guard c.first != nil, !c.hasBalance else { return nil }
    return s.balanceCol == nil ? "The file has no balance column, so only rows were compared."
                               : "No balance in the file could be read, so only rows were compared."
}

/// The account and which column is which.
struct ColumnPickers: View {
    @EnvironmentObject var store: Store
    let accountTitle: String
    @Binding var account: UUID?
    @Binding var statement: Statement
    var balance = false

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
            GridRow {
                Picker(accountTitle, selection: $account) { ForEach(store.data.accounts) { Text($0.name).tag(UUID?.some($0.id)) } }
                column("Date", $statement.dateCol)
            }
            GridRow {
                column("Description", $statement.textCol)
                column("Amount", $statement.amountCol)
            }
            if statement.amountCol == nil {
                GridRow {
                    column("Money out", $statement.debitCol)
                    column("Money in", $statement.creditCol)
                }
            }
            if balance { GridRow { column("Balance", $statement.balanceCol) } }
        }
    }

    private func column(_ title: String, _ selection: Binding<Int?>) -> some View {
        Picker(title, selection: selection) {
            Text("Not in this file").tag(Int?.none)
            ForEach(Array(statement.header.enumerated()), id: \.offset) { i, h in Text(h.isEmpty ? "Column \(i + 1)" : h).tag(Int?.some(i)) }
        }
    }
}

/// A row of the file that could not be read. Its text holds amounts, so hiding them hides it.
struct ProblemLine: View {
    @EnvironmentObject var store: Store
    let problem: Statement.Problem
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Line \(String(problem.line)): \(problem.reason.message)")
            if !store.amountsHidden { Text(problem.text).quiet().lineLimit(1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct CheckSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State private var statement: Statement?
    @State private var account: UUID?
    @State private var error: String?
    @State private var picking = false
    @State private var deleting: Transaction?
    @State private var correcting: StartCorrection?
    /// Fits the smallest window. Only snapshots ask for more.
    private let height: CGFloat
    /// The rows came from the bank link, so there are no columns or file to choose.
    private let fromBank: Bool

    /// A statement and an account can be given, so the file is not asked for.
    init(statement: Statement? = nil, account: UUID? = nil, height: CGFloat = 560, fromBank: Bool = false) {
        self.fromBank = fromBank
        _statement = State(initialValue: statement)
        _account = State(initialValue: account)
        self.height = height
    }

    var body: some View {
        let check = statement.flatMap { s in account.map { store.data.check(s, account: $0, through: fromBank ? .now : nil) } }
        VStack(alignment: .leading, spacing: 14) {
            Text(fromBank ? "Check against Montepio" : "Check a statement").font(.title2.weight(.semibold))
            if let statement {
                if fromBank {
                    Text("\(account.flatMap { store.account($0)?.name } ?? ""), compared with what was just fetched. Nothing is added by looking.")
                        .quiet().fixedSize(horizontal: false, vertical: true)
                } else {
                    ColumnPickers(accountTitle: "Account", account: $account,
                                  statement: Binding(get: { self.statement ?? statement }, set: { self.statement = $0 }), balance: true)
                }
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if !statement.ready {
                            Text("Choose the date, description and amount columns.").foregroundStyle(Theme.clay)
                        } else if let check {
                            findings(check, statement)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 10)
                }
            } else {
                Text("Compare an account with a statement from the bank. Nothing is added by checking.")
                    .quiet().fixedSize(horizontal: false, vertical: true)
                Picker("Account", selection: $account) { ForEach(store.data.accounts) { Text($0.name).tag(UUID?.some($0.id)) } }
                if let error { Text(error).foregroundStyle(Theme.clay).fixedSize(horizontal: false, vertical: true) }
            }
            HStack {
                if statement != nil && !fromBank { Button("Choose another file") { picking = true } }
                Spacer()
                if statement == nil {
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Choose file") { picking = true }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(22).frame(width: 720).frame(height: statement == nil ? nil : height)
        .background(Theme.paper)
        .onAppear { if account == nil { account = store.data.accounts.first?.id } }
        .fileImporter(isPresented: $picking, allowedContentTypes: statementTypes) { r in
            guard case .success = r else { return }
            switch readStatement(r) {
            case .success(let s): statement = s; error = nil
            case .failure(let f): statement = nil; error = f.message
            }
        }
        .confirmDelete("Delete this transaction?", item: $deleting,
                       message: { Text(warning($0, check)) }) { t in
            store.change { $0.deleteExtra(t.id) }
        }
        .confirmationDialog("Correct the starting balance?",
                            isPresented: Binding(get: { correcting != nil }, set: { if !$0 { correcting = nil } }), presenting: correcting) { c in
            Button("Correct") { store.change { $0.correctStart(c) } }
        } message: { c in
            Text("It changes from \(store.money(c.oldCents)) to \(store.money(c.newCents)).")
        }
        .showsMoney(store)
    }

    private func warning(_ t: Transaction, _ check: StatementCheck?) -> String {
        var out = "\(day(t.date)), \(t.text), \(store.money(t.cents, sign: true))."
        if check?.unreadable.isEmpty == false { out += " Some rows of the file could not be read. This may be one of those." }
        if let last = check?.last, Calendar.current.isDate(t.date, inSameDayAs: last) {
            out += fromBank ? " It is dated on the last day fetched, so the bank may not list it yet."
                : " It is dated on the file's last day, so it may have been booked after the export."
        }
        return out
    }

    // MARK: Findings

    @ViewBuilder private func findings(_ c: StatementCheck, _ s: Statement) -> some View {
        Text(checkHeadline(c, store, source: fromBank ? "bank" : "statement")).font(.headline)
            .foregroundStyle(c.matches ? Theme.ink : Theme.clay).fixedSize(horizontal: false, vertical: true)
        if let note = noBalanceNote(c, s) { quiet(note) }
        if let app = c.appEndCents, let bank = c.statementEndCents, app != bank {
            quiet("The app has \(store.money(app)) booked. The \(fromBank ? "bank" : "statement") says \(store.money(bank)).")
        }

        if let d = c.startDiff, d != 0, let first = c.first {
            heading(fromBank ? "There before the fetched rows begin" : "There before the file begins")
            quiet("Before the first row, on \(day(first)), the app was already \(store.money(abs(d))) \(d > 0 ? "higher" : "lower"). "
                  + "The starting balance is wrong, or history older than \(fromBank ? "these rows" : "the file") is.")
            if let fix = c.startCorrection {
                if !c.possibleSecond.isEmpty {
                    quiet("It may instead be a second identical payment, listed below. Pick one of the two, not both.")
                }
                HStack {
                    Text("Starting balance \(store.money(fix.oldCents)), corrected \(store.money(fix.newCents))").monospacedDigit()
                    Spacer()
                    Button("Correct starting balance") { correcting = fix }
                }
            } else {
                quiet("No correction is offered, because a row before the first one could not be read.")
            }
        }

        if !c.replaced.isEmpty {
            heading("Replaced by the bank?")
            quiet("The \(fromBank ? "bank" : "file") has one payment where the app has a payment and a return. "
                  + "Swapping them does not change today's balance.")
            ForEach(c.replaced) { swap($0) }
        }

        if !c.missing.isEmpty {
            heading("\(fromBank ? "At the bank" : "In the file"), missing in the app (\(c.missing.count))")
            ForEach(c.missing) { m in
                add(m.row, m.pendingInApp ? "The app has it as pending. Adding it settles that row." : nil)
            }
        }

        if !c.extra.isEmpty {
            heading("In the app, not \(fromBank ? "at the bank" : "in the file") (\(c.extra.count))")
            ForEach(c.extra) { t in
                line(t) {
                    Button("Delete", role: .destructive) { deleting = t }.accessibilityLabel("Delete \(spoken(t))")
                }
            }
        }

        if !c.possibleSecond.isEmpty {
            heading("May be a second identical payment")
            quiet("The app has this once. Add it again only if you paid twice.")
            ForEach(c.possibleSecond, id: \.line) { add($0, nil) }
        }

        if !c.unreadable.isEmpty {
            heading("Rows that could not be read (\(c.unreadable.count))")
            ForEach(c.unreadable) { ProblemLine(problem: $0) }
        }

        if !c.breaks.isEmpty {
            heading("Where the file's own balance does not add up (\(c.breaks.count))")
            ForEach(c.breaks) { b in
                Text("Line \(String(b.line)): expected \(store.money(b.expected)), found \(store.money(b.found))").monospacedDigit()
            }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.headline).padding(.top, 10).accessibilityAddTraits(.isHeader)
    }

    private func quiet(_ text: String) -> some View {
        Text(text).quiet().fixedSize(horizontal: false, vertical: true)
    }

    private func spoken(_ t: Transaction) -> String { "\(t.text), \(store.money(t.cents, sign: true)), \(day(t.date))" }

    private func swap(_ r: Replacement) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            line(r.charge) { EmptyView() }
            line(r.refund) { EmptyView() }
            quiet("\(fromBank ? "At the bank" : "In the file") instead:")
            line(r.row) {
                Button("Swap") { store.change { $0.replace(r) } }
                    .accessibilityLabel("Swap \(spoken(r.charge)) and \(spoken(r.refund)) for \(spoken(r.row))")
            }
        }
        .padding(.bottom, 6)
    }

    private func add(_ row: Statement.Row, _ note: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            line(row.transaction) {
                Button("Add") { store.change { $0.addMissing(row) } }.accessibilityLabel("Add \(spoken(row.transaction))")
            }
            if let note { quiet(note) }
        }
    }

    private func line(_ t: Transaction, @ViewBuilder action: () -> some View) -> some View {
        HStack(spacing: 10) {
            Text(day(t.date)).quiet().frame(width: 95, alignment: .leading)
            Text(t.text).lineLimit(1)
            Spacer()
            Amount(t.cents, sign: true).monospacedDigit()
            action().frame(width: 70, alignment: .trailing)
        }
    }
}
