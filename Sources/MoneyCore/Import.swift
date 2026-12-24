import Foundation

/// Reads a bank statement saved as CSV. It guesses the separator, the text encoding, where the
/// table starts and which column is which. The person confirms the guess before anything is saved.
public struct Statement {
    public var header: [String]
    public var rows: [[String]]
    public var dateCol: Int?
    public var textCol: Int?
    public var amountCol: Int?
    public var debitCol: Int?
    public var creditCol: Int?
    public var stateCol: Int?
    /// The bank's running balance. Only read to check the file, never stored.
    public var balanceCol: Int?
    /// For each of `rows`, the line of the file where it starts, counting from 1.
    private var lines: [Int]

    /// A readable row of the file.
    public struct Row: Equatable {
        public let line: Int
        public let transaction: Transaction
        /// The bank's balance after this row, when the file has one.
        public let balance: Int?
    }

    /// A row that could not be read, or not all of it.
    public struct Problem: Equatable, Identifiable {
        public enum Reason: Equatable {
            case noDate, noAmount, unreadableBalance, notATableRow, columnsNotChosen

            public var message: String {
                switch self {
                case .noDate: "No date"
                case .noAmount: "No amount"
                case .unreadableBalance: "Unreadable balance"
                case .notATableRow: "Not a table row"
                case .columnsNotChosen: "The date, description or amount column is not chosen"
                }
            }
        }
        public var id: Int { line }
        public let line: Int
        public let reason: Reason
        public let text: String
        /// Something in the row reads as an amount, so it is probably a movement.
        public let hasAmount: Bool
        /// The row itself was still read. Only its balance was not.
        public var stillRead: Bool { reason == .unreadableBalance }
    }

    public init?(_ raw: Data) {
        guard let s = String(data: raw, encoding: .utf8) ?? String(data: raw, encoding: .windowsCP1252) else { return nil }
        let text = s.replacingOccurrences(of: "\u{FEFF}", with: "")
        let best = [";", ",", "\t"].map { Character($0) }
            .map { Self.parse(text, $0) }
            .max { Self.score($0.map(\.cells)) < Self.score($1.map(\.cells)) } ?? []
        guard let h = best.firstIndex(where: { Self.looksLikeHeader($0.cells) }) else { return nil }
        header = best[h].cells.map { $0.trimmingCharacters(in: .whitespaces) }
        let width = header.count
        let body = best[(h + 1)...].filter { $0.cells.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
        // A line with a single cell is left as it is, so that it can be told apart and reported.
        rows = body.map { $0.cells.count < 2 ? $0.cells : $0.cells + Array(repeating: "", count: max(0, width - $0.cells.count)) }
        lines = body.map(\.line)

        let names = header.map(\.folded)
        func find(_ words: [String]) -> Int? {
            for w in words { if let i = names.firstIndex(where: { $0.contains(w) }) { return i } }
            return nil
        }
        dateCol = find(["DATA MOV", "DATA OPER", "DATA LANC", "DATA", "DATE"])
        textCol = find(["DESCRI", "MOVIMENTO", "HISTORICO", "DETALHE", "DESCRIPTION"])
        if textCol == dateCol { textCol = nil }
        debitCol = find(["DEBITO", "DEBIT"])
        creditCol = find(["CREDITO", "CREDIT"])
        amountCol = find(["MONTANTE", "IMPORTANCIA", "IMPORTE", "VALOR (", "AMOUNT"])
            ?? names.firstIndex { $0.contains("VALOR") && !$0.contains("DATA") }
        if debitCol != nil && debitCol == creditCol { debitCol = nil; creditCol = nil }
        if debitCol != nil && creditCol != nil { amountCol = nil }
        stateCol = names.firstIndex { ["ESTADO", "SITUACAO", "STATUS"].contains($0) }
        let balances = names.indices.filter { names[$0].contains("SALDO") || names[$0].contains("BALANCE") }
        balanceCol = balances.first { !names[$0].contains("DISPON") && !names[$0].contains("AVAILABLE") } ?? balances.first
    }

    public var ready: Bool {
        dateCol != nil && textCol != nil && (amountCol != nil || debitCol != nil || creditCol != nil)
    }

    /// Returns the readable rows and how many were skipped, so nothing disappears silently.
    public func transactions(account: UUID) -> (found: [Transaction], skipped: Int) {
        let r = read(account: account)
        return (r.rows.map(\.transaction), r.problems.filter { !$0.stillRead }.count)
    }

    /// Every row after the header that is not blank ends up in `rows`, or in `problems`.
    /// A row with an unreadable balance is in both.
    public func read(account: UUID) -> (rows: [Row], problems: [Problem]) {
        var out: [Row] = [], problems: [Problem] = []
        for (r, line) in zip(rows, lines) {
            func cell(_ i: Int?) -> String { i.flatMap { $0 < r.count ? r[$0] : nil } ?? "" }
            func blank(_ s: String) -> Bool { s.allSatisfy { $0.isWhitespace || "-–—".contains($0) } }
            var cents: Int?
            if let a = amountCol { cents = Money.parse(cell(a)) }
            else {
                // A cell with something unreadable in it is not the same as an empty one.
                let debit = cell(debitCol), credit = cell(creditCol)
                let d = blank(debit) ? 0 : Money.parse(debit).map(abs)
                let c = blank(credit) ? 0 : Money.parse(credit).map(abs)
                if let d, let c, d != 0 || c != 0 { cents = c - d }
            }
            func report(_ reason: Problem.Reason) {
                let echo = r.map(\.hidingLongNumbers).joined(separator: "; ")
                let amounts = [amountCol, debitCol, creditCol].contains { Money.parse(cell($0)) != nil }
                problems.append(Problem(line: line, reason: reason, text: echo, hasAmount: amounts))
            }
            guard r.count >= 2 else { report(.notATableRow); continue }
            guard ready, let dc = dateCol, let tc = textCol else { report(.columnsNotChosen); continue }
            guard let date = Self.date(cell(dc)) else { report(.noDate); continue }
            guard let v = cents else { report(.noAmount); continue }
            let written = cell(balanceCol), balance = Money.parse(written)
            if balance == nil, !blank(written) { report(.unreadableBalance) }
            let t = cell(tc).split(whereSeparator: \.isWhitespace).joined(separator: " ").hidingLongNumbers
            let state = cell(stateCol).folded
            out.append(Row(line: line,
                           transaction: Transaction(accountID: account, date: date, text: t.isEmpty ? "No description" : t, cents: v,
                                                    pending: state.hasPrefix("PEND") || state.hasPrefix("CATIV")),
                           balance: balance))
        }
        return (out, problems)
    }

    public static func date(_ raw: String) -> Date? {
        let p = raw.trimmingCharacters(in: .whitespaces).prefix(10).split { "-/.".contains($0) }.compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        var (y, m, d) = p[0] > 31 ? (p[0], p[1], p[2]) : (p[2], p[1], p[0])
        if y < 100 { y += 2000 }
        guard (1...12).contains(m), (1...31).contains(d), (1990...2100).contains(y) else { return nil }
        // Midday, so a change of time zone never moves it to another day.
        // A day the month does not have, such as 31 February, would roll over into the next one.
        guard let date = Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: 12)),
              Calendar.current.component(.day, from: date) == d else { return nil }
        return date
    }

    static func looksLikeHeader(_ r: [String]) -> Bool {
        let n = r.map(\.folded)
        let money = ["VALOR", "MONTANTE", "IMPORT", "DEBITO", "CREDITO", "AMOUNT", "DEBIT", "CREDIT"]
        return r.count >= 3 && n.contains { $0.contains("DATA") || $0.contains("DATE") }
            && n.contains { c in money.contains { c.contains($0) } }
    }
    static func score(_ rows: [[String]]) -> Int { (rows.contains(where: looksLikeHeader) ? 1000 : 0) + (rows.map(\.count).max() ?? 0) }

    /// The rows of the file, each with the line it starts on. A quoted field may span lines.
    /// A quote only opens one at the start of a field and when it is properly closed. Any other quote
    /// is ordinary text, so that a stray one cannot swallow the rows after it.
    static func parse(_ s: String, _ sep: Character) -> [(line: Int, cells: [String])] {
        var rows: [(line: Int, cells: [String])] = [], row: [String] = [], field = "", quoted = false
        let chars = Array(s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
        var i = 0, line = 1, start = 1
        /// The first quote that is not doubled must be followed by the end of the field.
        func closes(after open: Int) -> Bool {
            var j = open + 1
            while j < chars.count {
                if chars[j] != "\"" { j += 1; continue }
                if j + 1 < chars.count, chars[j + 1] == "\"" { j += 2; continue }
                var k = j + 1
                while k < chars.count, chars[k] != sep, chars[k] != "\n", chars[k].isWhitespace { k += 1 }
                return k == chars.count || chars[k] == sep || chars[k] == "\n"
            }
            return false
        }
        while i < chars.count {
            let c = chars[i]
            if c == "\n" { line += 1 }
            if quoted {
                if c == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" { field.append("\""); i += 1 } else { quoted = false }
                } else { field.append(c) }
            } else if c == "\"", field.allSatisfy(\.isWhitespace), closes(after: i) { quoted = true }
            else if c == sep { row.append(field); field = "" }
            else if c == "\n" { row.append(field); rows.append((start, row)); row = []; field = ""; start = line }
            else { field.append(c) }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append((start, row)) }
        return rows
    }
}

// MARK: Subscriptions

public struct Subscription: Identifiable, Hashable {
    public var id: String { key }
    public let key: String
    public let name: String
    public let cents: Int
    public let days: Int
    public let next: Date
    public let previousCents: Int
    public var period: String { days < 10 ? "Weekly" : days < 40 ? "Monthly" : days < 100 ? "Quarterly" : "Yearly" }
    public var yearlyCents: Int { cents * (days < 10 ? 52 : days < 40 ? 12 : days < 100 ? 4 : 1) }
    public var priceRise: Bool { cents > previousCents }
}

public extension VaultData {
    /// Same merchant, steady amount, regular gap. Weekly, monthly and quarterly need three charges, yearly needs two.
    /// Shopping at one supermarket every week is regular too, so the amount has to repeat,
    /// except for bills and rent, which may vary.
    func subscriptions(now: Date = .now) -> [Subscription] {
        let mayVary = Set(categories.filter { [.bills, .home, .subscriptions].contains($0.role) }.map(\.id))
        let groups = Dictionary(grouping: transactions.filter { $0.cents < 0 && !$0.isTransfer && !$0.isPending }) { $0.text.merchantKey }
        return groups.compactMap { key, list -> Subscription? in
            guard !ignoredSubscriptions.contains(key), list.count >= 2 else { return nil }
            let l = list.sorted { $0.date < $1.date }
            let gaps = zip(l, l.dropFirst()).map { Int(($1.date.timeIntervalSince($0.date) / 86_400).rounded()) }
            let mid = gaps.sorted()[gaps.count / 2]
            let ranges: [(ClosedRange<Int>, Int)] = [(6...8, 7), (26...35, 30), (85...97, 91), (350...380, 365)]
            guard let (range, days) = ranges.first(where: { $0.0.contains(mid) }),
                  gaps.allSatisfy(range.contains), days == 365 || l.count >= 3 else { return nil }
            let amounts = l.map { -$0.cents }.sorted(), median = amounts[amounts.count / 2]
            let varies = l.last!.categoryID.map(mayVary.contains) ?? false
            let repeats = zip(l, l.dropFirst()).filter { abs($0.cents - $1.cents) * 100 <= abs($0.cents) }.count
            guard amounts.allSatisfy({ abs($0 - median) * 100 <= median * (varies ? 50 : 25) }),
                  varies || repeats * 2 >= gaps.count else { return nil }
            let unit: DateComponents = days == 7 ? .init(day: 7) : days == 30 ? .init(month: 1) : days == 91 ? .init(month: 3) : .init(year: 1)
            guard let next = Calendar.current.date(byAdding: unit, to: l.last!.date),
                  next > now.addingTimeInterval(-10 * 86_400) else { return nil } // cancelled
            return Subscription(key: key, name: key.capitalized, cents: -l.last!.cents, days: days, next: next,
                                previousCents: -l[l.count - 2].cents)
        }.sorted { $0.next < $1.next }
    }

    /// Current accounts and cash, less the regular charges expected in the next 30 days.
    func afterNextCharges(now: Date = .now, charges: [Subscription]? = nil) -> Int {
        let daily = accounts.filter { $0.kind == .current || $0.kind == .cash }.reduce(0) { $0 + balance($1) }
        let end = now.addingTimeInterval(30 * 86_400)
        return (charges ?? subscriptions(now: now)).reduce(daily) { left, s in
            guard s.next <= end else { return left }
            let times = 1 + max(0, Int(end.timeIntervalSince(max(s.next, now)) / 86_400)) / s.days
            return left - s.cents * times
        }
    }
}
