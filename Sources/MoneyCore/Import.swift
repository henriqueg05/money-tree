import Foundation

/// Reads a bank statement saved as CSV, or as an HTML table. It guesses the separator, the text
/// encoding, where the table starts and which column is which. The person confirms the guess before
/// anything is saved.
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
            case noDate, noAmount, unreadableBalance, notATableRow, columnsNotChosen, balanceLine

            public var message: String {
                switch self {
                case .noDate: "No date"
                case .noAmount: "No amount"
                case .unreadableBalance: "Unreadable balance"
                case .notATableRow: "Not a table row"
                case .columnsNotChosen: "The date, description or amount column is not chosen"
                case .balanceLine: "A balance line, not a payment"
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

    /// A real Excel file, old (.xls) or new (.xlsx), told by its first bytes. It cannot be read.
    public static func isExcel(_ raw: Data) -> Bool {
        raw.starts(with: [0xD0, 0xCF, 0x11, 0xE0]) || raw.starts(with: [0x50, 0x4B, 0x03, 0x04])
    }

    public init?(_ raw: Data) {
        guard !Self.isExcel(raw), let text = StatementText.decode(raw) else { return nil }
        let best: HTMLTable.Rows
        if HTMLTable.isPage(text) {
            // A page may lay itself out with tables. The statement is the longest one with a header.
            func length(_ t: HTMLTable.Rows) -> Int {
                t.firstIndex { Self.looksLikeHeader($0.cells) }.map { t.count - $0 } ?? 0
            }
            best = HTMLTable.tables(text).max { length($0) < length($1) } ?? []
        } else {
            best = [";", ",", "\t"].map { Character($0) }
                .map { Self.parse(text, $0) }
                .max { Self.score($0.map(\.cells)) < Self.score($1.map(\.cells)) } ?? []
        }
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
                let amounts = reason != .balanceLine && [amountCol, debitCol, creditCol].contains { Money.parse(cell($0)) != nil }
                problems.append(Problem(line: line, reason: reason, text: echo, hasAmount: amounts))
            }
            guard r.count >= 2 else { report(.notATableRow); continue }
            guard ready, let dc = dateCol, let tc = textCol else { report(.columnsNotChosen); continue }
            guard let date = Self.date(cell(dc)) else { report(.noDate); continue }
            guard let v = cents else { report(.noAmount); continue }
            let written = cell(balanceCol), balance = Money.parse(written)
            let t = cell(tc).split(whereSeparator: \.isWhitespace).joined(separator: " ").hidingLongNumbers
            // A balance written as if it were a row moves nothing. With a balance of its own that differs, it is a payment.
            if Self.namesABalance(t), balance.map({ abs($0) == abs(v) }) ?? true { report(.balanceLine); continue }
            if balance == nil, !blank(written) { report(.unreadableBalance) }
            let state = cell(stateCol).folded
            out.append(Row(line: line,
                           transaction: Transaction(accountID: account, date: date, text: t.isEmpty ? "No description" : t, cents: v,
                                                    pending: state.hasPrefix("PEND") || state.hasPrefix("CATIV")),
                           balance: balance))
        }
        return (out, problems)
    }

    /// Only the whole of a bank's own wording, so that no merchant is taken for it.
    static func namesABalance(_ text: String) -> Bool {
        text.folded.range(of: #"^SALDO (INICIAL|FINAL|ANTERIOR|CONTABILISTICO|DISPONIVEL)( (INICIAL|FINAL))?( (EM|A) [0-9./-]+)?( ?:)?$"#,
                          options: .regularExpression) != nil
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
    /// The latest charge, which `next` is counted from.
    public let last: Date
    /// Listed because the owner labelled its payments Subscriptions. Only those payments are used.
    public var labelled = false
    /// The charge dates show no interval and none was chosen, so it is taken as monthly.
    public var assumed = false
    /// The owner chose the interval.
    public var chosen = false
    /// No charge for more than one and a half intervals.
    public var lapsed = false
    /// When the owner said it was cancelled.
    public var cancelled: Date?
    /// Cancelled, and the day has come.
    public var ended = false
    /// Whether it counts in totals and in what is expected.
    public var active: Bool { !lapsed && !ended }
    /// Whether a charge on this date is still expected: none is from the cancel day on.
    public func expects(_ date: Date) -> Bool { cancelled.map { date < Calendar.current.startOfDay(for: $0) } ?? true }
    public var period: String {
        days < 10 ? "Weekly" : days < 40 ? "Monthly" : days < 100 ? "Quarterly" : days < 200 ? "Every 6 months" : "Yearly"
    }
    public var yearlyCents: Int { cents * (days < 10 ? 52 : days < 40 ? 12 : days < 100 ? 4 : days < 200 ? 2 : 1) }
    public var priceRise: Bool { cents > previousCents }
    /// The interval in days or months.
    var step: DateComponents {
        days < 10 ? .init(day: 7) : days < 40 ? .init(month: 1) : days < 100 ? .init(month: 3)
            : days < 200 ? .init(month: 6) : .init(month: 12)
    }
}

public extension VaultData {
    /// The subscriptions that count: what totals, plans and forecasts go by.
    func subscriptions(now: Date = .now) -> [Subscription] { allSubscriptions(now: now).filter(\.active) }

    /// Every listed subscription, those that stopped charging or were cancelled included.
    ///
    /// A merchant with a payment labelled Subscriptions is listed by the label alone. Any other needs
    /// the same merchant, a steady amount and a regular gap: weekly, monthly and quarterly need three
    /// charges, yearly needs two. Shopping at one supermarket every week is regular too, so the amount
    /// has to repeat, except for bills and rent, which may vary.
    func allSubscriptions(now: Date = .now) -> [Subscription] {
        let mayVary = Set(categories.filter { [.bills, .home, .subscriptions].contains($0.role) }.map(\.id))
        let marks = subscriptionMarks
        let labelled = labelledPayments()
        let back = Set(marks.ignoredUnlabelled)
        let byLabel = labelled.filter { !ignoredSubscriptions.contains($0.key) || back.contains($0.key) }
            .map { labelledSubscription($0.key, $0.value, marks: marks, now: now) }
        let groups = Dictionary(grouping: transactions.filter { $0.cents < 0 && !$0.isTransfer && !$0.isPending }) { $0.text.merchantKey }
        func found(_ key: String, _ list: [Transaction]) -> Subscription? {
            guard list.count >= 2 else { return nil }
            let l = list.sorted { $0.date < $1.date }
            let gaps = zip(l, l.dropFirst()).map { Int(($1.date.timeIntervalSince($0.date) / 86_400).rounded()) }
            let mid = gaps.sorted()[gaps.count / 2]
            let ranges: [(ClosedRange<Int>, Int)] = [(6...8, 7), (26...35, 30), (85...97, 91), (350...380, 365)]
            guard let (range, days) = ranges.first(where: { $0.0.contains(mid) }),
                  gaps.allSatisfy(range.contains), days == 365 || l.count >= 3, !isEveryday(l) else { return nil }
            let amounts = l.map { -$0.cents }.sorted(), median = amounts[amounts.count / 2]
            let varies = l.last!.categoryID.map(mayVary.contains) ?? false
            let repeats = zip(l, l.dropFirst()).filter { abs($0.cents - $1.cents) * 100 <= abs($0.cents) }.count
            guard amounts.allSatisfy({ abs($0 - median) * 100 <= median * (varies ? 50 : 25) }),
                  varies || repeats * 2 >= gaps.count else { return nil }
            let unit: DateComponents = days == 7 ? .init(day: 7) : days == 30 ? .init(month: 1) : days == 91 ? .init(month: 3) : .init(year: 1)
            guard let next = Calendar.current.date(byAdding: unit, to: l.last!.date),
                  next > now.addingTimeInterval(-10 * 86_400) else { return nil } // cancelled
            return Subscription(key: key, name: key.capitalized, cents: -l.last!.cents, days: days, next: next,
                                previousCents: -l[l.count - 2].cents, last: l.last!.date)
        }
        let steady = groups.compactMap { key, list -> Subscription? in
            guard labelled[key] == nil, !ignoredSubscriptions.contains(key) else { return nil }
            // One cancelled stays listed, and one taken back counts again, whatever the dates show now.
            if marks.cancellations[key] != nil { return markedSubscription(key, list, marks: marks, now: now) }
            if let s = found(key, list) { return s }
            guard let kept = marks.stillActive[key] else { return nil }
            let s = markedSubscription(key, list, marks: marks, now: now)
            return now.timeIntervalSince(kept) <= Double(s.days) * 1.5 * 86_400 ? s : nil
        }
        return (byLabel + steady).sorted { ($0.next, $0.key) < ($1.next, $1.key) }
    }

    /// A merchant without the label that the owner has spoken about: cancelled, or still active.
    private func markedSubscription(_ key: String, _ rows: [Transaction], marks: SubscriptionMarks,
                                    now: Date) -> Subscription {
        let all = rows.sorted { $0.date < $1.date }
        let mark = marks.cancellations[key]
        let l = chargesBefore(mark, all)
        let gaps = zip(l, l.dropFirst()).map { Int(($1.date.timeIntervalSince($0.date) / 86_400).rounded()) }
        let ranges: [(ClosedRange<Int>, Int)] = [(6...8, 7), (26...35, 30), (85...97, 91), (175...190, 182), (350...380, 365)]
        let shown = gaps.isEmpty ? nil : ranges.first { $0.0.contains(gaps.sorted()[gaps.count / 2]) }?.1
        let chosen = marks.months[key].flatMap { [1: 30, 3: 91, 6: 182, 12: 365][$0] }
        let last = l.last!
        var out = Subscription(key: key, name: key.capitalized, cents: -last.cents, days: chosen ?? shown ?? 30,
                               next: last.date, previousCents: -l[max(0, l.count - 2)].cents, last: last.date)
        out.assumed = chosen == nil && shown == nil
        out.chosen = chosen != nil
        out.cancelled = mark?.cancelledDate
        out.ended = hasCome(mark?.cancelledDate, now: now)
        let calendar = Calendar.current, step = out.step
        var times = 1, next = last.date
        repeat {
            next = calendar.date(byAdding: DateComponents(month: step.month.map { $0 * times }, day: step.day.map { $0 * times }),
                                 to: last.date) ?? now
            times += 1
        } while next < calendar.startOfDay(for: now)
        return Subscription(key: out.key, name: out.name, cents: out.cents, days: out.days, next: next,
                            previousCents: out.previousCents, last: out.last, assumed: out.assumed, chosen: out.chosen,
                            cancelled: out.cancelled, ended: out.ended)
    }

    /// The charges up to the cancellation, or "paid until". All of them when none is that old.
    private func chargesBefore(_ mark: SubscriptionCancellation?, _ sorted: [Transaction]) -> [Transaction] {
        guard let mark else { return sorted }
        let end = Calendar.current.startOfDay(for: max(mark.cancelledDate, mark.paidUntil ?? mark.cancelledDate))
        let before = sorted.filter { Calendar.current.startOfDay(for: $0.date) <= end }
        return before.isEmpty ? sorted : before
    }

    private func hasCome(_ date: Date?, now: Date) -> Bool {
        date.map { Calendar.current.startOfDay(for: $0) <= Calendar.current.startOfDay(for: now) } ?? false
    }

    /// Every charge of a cancelled subscription, once the day has come: no longer usual spending.
    internal func cancelledCharges(now: Date) -> Set<UUID> {
        guard !subscriptionMarks.cancellations.isEmpty else { return [] }
        let covered = costKeys, labels = subscriptionCategories
        let gone = allSubscriptions(now: now).filter { $0.ended && !covered.contains($0.key) }
        let labelledOnly = Dictionary(gone.map { ($0.key, $0.labelled) }) { a, _ in a }
        guard !gone.isEmpty else { return [] }
        return Set(transactions.filter { t in
            guard t.cents < 0, !t.isTransfer, let labelled = labelledOnly[t.text.merchantKey] else { return false }
            return !labelled || t.categoryID.map(labels.contains) == true
        }.map(\.id))
    }

    /// Labelled Subscriptions, but marked "Not regular" at a time that cannot be told: offered back.
    func notRegular(now: Date = .now) -> [Subscription] {
        let marks = subscriptionMarks
        let labelled = labelledPayments()
        let held = Set(ignoredSubscriptions).subtracting(marks.ignoredUnlabelled).subtracting(costKeys)
        return held.compactMap { key in labelled[key].map { labelledSubscription(key, $0, marks: marks, now: now) } }
            .sorted { $0.key < $1.key }
    }

    /// The categories that stand for subscriptions, whatever they are called.
    internal var subscriptionCategories: Set<UUID> { Set(categories.filter { $0.role == .subscriptions }.map(\.id)) }

    /// Money out labelled Subscriptions, pending rows included, by merchant.
    internal func labelledPayments() -> [String: [Transaction]] {
        let ids = subscriptionCategories
        let rows = transactions.filter { $0.cents < 0 && !$0.isTransfer && $0.categoryID.map(ids.contains) == true }
        return Dictionary(grouping: rows) { $0.text.merchantKey }.filter { !$0.key.isEmpty }
    }

    private func labelledSubscription(_ key: String, _ rows: [Transaction], marks: SubscriptionMarks,
                                      now: Date) -> Subscription {
        let l = chargesBefore(marks.cancellations[key], rows.sorted { $0.date < $1.date }), last = l.last!
        let gaps = zip(l, l.dropFirst()).map { Int(($1.date.timeIntervalSince($0.date) / 86_400).rounded()) }
        let ranges: [(ClosedRange<Int>, Int)] = [(6...8, 7), (26...35, 30), (85...97, 91), (175...190, 182), (350...380, 365)]
        // Most gaps have to agree. Weekly only when all of at least three do.
        let shown = ranges.first { range, days in
            days == 7 ? gaps.count >= 3 && gaps.allSatisfy(range.contains) : gaps.filter(range.contains).count * 2 > gaps.count
        }?.1
        let chosen = marks.months[key].flatMap { [1: 30, 3: 91, 6: 182, 12: 365][$0] }
        var out = Subscription(key: key, name: key.capitalized, cents: -last.cents, days: chosen ?? shown ?? 30,
                               next: last.date, previousCents: -l[max(0, l.count - 2)].cents, last: last.date)
        out.labelled = true
        out.assumed = chosen == nil && shown == nil
        out.chosen = chosen != nil
        out.cancelled = marks.cancellations[key]?.cancelledDate
        out.ended = hasCome(out.cancelled, now: now)
        let limit = Double(out.days) * 1.5 * 86_400
        let old = now.timeIntervalSince(last.date) > limit
        out.lapsed = old && marks.stillActive[key].map { now.timeIntervalSince($0) <= limit } != true
        let calendar = Calendar.current, step = out.step
        var times = 1, next = last.date
        repeat {
            next = calendar.date(byAdding: DateComponents(month: step.month.map { $0 * times }, day: step.day.map { $0 * times }),
                                 to: last.date) ?? now
            times += 1
            // One the owner says is still active moves on to a date still ahead.
        } while old && !out.lapsed && next < calendar.startOfDay(for: now)
        return Subscription(key: out.key, name: out.name, cents: out.cents, days: out.days, next: next,
                            previousCents: out.previousCents, last: out.last, labelled: true, assumed: out.assumed,
                            chosen: out.chosen, lapsed: out.lapsed, cancelled: out.cancelled, ended: out.ended)
    }

    /// The merchants a regular cost already stands for: their subscription is not counted as well.
    internal var costKeys: Set<String> { Set(regularCosts.flatMap { $0.keys + [$0.name.merchantKey] }) }

    /// Current accounts and cash, less the regular costs and charges expected in the next 30 days.
    /// Costs still unpaid from before count too, at my part.
    func afterNextCharges(now: Date = .now, charges: [Subscription]? = nil) -> Int {
        let daily = accounts.filter { $0.kind == .current || $0.kind == .cash }.reduce(0) { $0 + balance($1) }
        let end = now.addingTimeInterval(30 * 86_400)
        let costs = costBook(now: now, pending: true).due(from: .distantPast, to: end).reduce(0) { $0 + $1.myCents }
        let covered = costKeys
        return (charges ?? subscriptions(now: now)).reduce(daily - costs) { left, s in
            guard !covered.contains(s.key), s.next <= end, s.expects(s.next) else { return left }
            let until = s.cancelled.map { min(end, Calendar.current.startOfDay(for: $0).addingTimeInterval(-1)) } ?? end
            let times = 1 + max(0, Int(until.timeIntervalSince(max(s.next, now)) / 86_400)) / s.days
            return left - s.cents * times
        }
    }
}
