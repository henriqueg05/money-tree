import Foundation

// Revolut's trading account statement, saved as CSV, into investments. Only rows that are wholly
// understood are imported; every other one is counted or listed.

public struct RevolutStatement {
    public let header: [String]
    public let rows: [[String]]
    public var dateCol: Int?
    public var tickerCol: Int?
    public var typeCol: Int?
    public var quantityCol: Int?
    /// Only read to tell rows apart.
    public var priceCol: Int?
    public var totalCol: Int?
    public var currencyCol: Int?
    /// Units of the currency for one euro.
    public var rateCol: Int?
    /// For each of `rows`, the line of the file where it starts, counting from 1.
    fileprivate let lines: [Int]

    /// Nil when the file is not text with a header of at least three columns.
    public init?(_ raw: Data) {
        guard !Statement.isExcel(raw), let text = StatementText.decode(raw) else { return nil }
        let best = [",", ";", "\t"].map { Statement.parse(text, Character($0)) }
            .max { ($0.first?.cells.count ?? 0) < ($1.first?.cells.count ?? 0) } ?? []
        func filled(_ cells: [String]) -> Bool { cells.contains { !$0.allSatisfy(\.isWhitespace) } }
        guard let h = best.firstIndex(where: { $0.cells.count >= 3 && filled($0.cells) }) else { return nil }
        header = best[h].cells.map { $0.trimmingCharacters(in: .whitespaces) }
        let body = best[(h + 1)...].filter { filled($0.cells) }
        rows = body.map(\.cells)
        lines = body.map(\.line)
        let names = header.map { $0.folded.replacingOccurrences(of: " ", with: "") }
        func find(_ name: String) -> Int? { names.firstIndex(of: name) }
        dateCol = find("DATE")
        tickerCol = find("TICKER")
        typeCol = find("TYPE")
        quantityCol = find("QUANTITY")
        priceCol = find("PRICEPERSHARE")
        totalCol = find("TOTALAMOUNT")
        currencyCol = find("CURRENCY")
        rateCol = find("FXRATE")
    }

    public var ready: Bool {
        [dateCol, tickerCol, typeCol, quantityCol, totalCol, currencyCol].allSatisfy { $0 != nil }
    }
}

public struct RevolutImport: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case purchase, sale, dividend, fee, split }

    /// A row that is added.
    public struct Item: Equatable, Sendable {
        public let line: Int
        public let day: CalendarDay
        public let kind: Kind
        public let ticker: String
        public let currency: String
        /// Zero for a split.
        public let euroCents: Int
        /// Bought or sold; for a split, the change. Nil for a dividend or fee.
        public let units: Decimal?
        /// Units after for each unit before, for a split.
        public let ratio: Decimal?
        /// The row creates the holding, or belongs to one this import creates.
        public let newHolding: Bool
    }

    public struct Problem: Equatable, Sendable {
        public enum Reason: Equatable, Sendable {
            case columnsNotChosen, notATableRow, noDate, noType, noTicker, noQuantity, noAmount, noCurrency
            case unreadableRate, noRate, notPositive, severalHoldings, nothingToSplit, splitAlreadyThere
            case soldMoreThanHeld, notSaved

            public var message: String {
                switch self {
                case .columnsNotChosen: "A needed column is not chosen"
                case .notATableRow: "Not a table row"
                case .noDate: "No readable date"
                case .noType: "No type"
                case .noTicker: "No ticker, so it belongs to no holding"
                case .noQuantity: "No readable quantity"
                case .noAmount: "No readable amount"
                case .noCurrency: "No currency"
                case .unreadableRate: "Unreadable FX rate"
                case .noRate: "No FX rate for this day"
                case .notPositive: "The amount or quantity is not above zero"
                case .severalHoldings: "More than one holding matches the ticker"
                case .nothingToSplit: "No units held to split"
                case .splitAlreadyThere: "A split is already recorded around this day"
                case .soldMoreThanHeld: "Sells more than is held, so nothing of this holding was added"
                case .notSaved: "Could not be saved"
                }
            }
        }
        public let line: Int
        public let reason: Reason
        public let text: String
    }

    /// Oldest first.
    public var items: [Item] = []
    public var duplicates = 0
    /// Cash top-ups and withdrawals.
    public var ignored = 0
    /// Types not imported, as written, with the number of rows of each.
    public var unknownKinds: [String: Int] = [:]
    public var problems: [Problem] = []
    public var newHoldings = 0

    public func count(_ kind: Kind) -> Int { items.filter { $0.kind == kind }.count }
}

/// One row that was read.
private struct RevolutRow {
    let line: Int, day: CalendarDay, time: String, kind: RevolutImport.Kind, ticker: String, currency: String
    /// In the row's currency.
    let totalCents: Int
    let euroCents: Int
    let units: Decimal
    let source: String, echo: String

    /// As the ledger takes the events of one day.
    var order: Int {
        switch kind {
        case .split: 0
        case .purchase: 1
        case .sale: 2
        case .dividend, .fee: 3
        }
    }
}

/// "$1,234.56", "USD 12.30", "-3". A comma is only read where it parts thousands.
private func revolutNumber(_ raw: String, currency: String) -> Decimal? {
    var s = raw.uppercased().replacingOccurrences(of: "\u{2212}", with: "-")
    for mark in ["US$", currency, "USD", "EUR", "GBP", "GBX", "CHF", "$", "€", "£"] where !mark.isEmpty {
        s = s.replacingOccurrences(of: mark, with: "")
    }
    s.removeAll(where: \.isWhitespace)
    let negative = s.hasPrefix("-")
    if negative || s.hasPrefix("+") { s.removeFirst() }
    guard s.range(of: #"^(([0-9]{1,3}(,[0-9]{3})+|[0-9]+)(\.[0-9]+)?|\.[0-9]+)$"#, options: .regularExpression) != nil,
          let value = Decimal(string: s.replacingOccurrences(of: ",", with: ""), locale: Locale(identifier: "en_US_POSIX")),
          value < 1_000_000_000_000 else { return nil }
    return negative ? -value : value
}

/// The day of "2027-03-05" or "2027-03-05T14:30:00.123Z". Any other order of day and month is not guessed.
private func revolutDay(_ raw: String) -> CalendarDay? {
    let head = String(raw.prefix(10)).replacingOccurrences(of: "/", with: "-")
    let rest = raw.dropFirst(10)
    guard rest.isEmpty || rest.first == "T" || rest.first == " " else { return nil }
    return CalendarDay(head)
}

public extension VaultData {
    /// What importing the statement would do. Changes nothing.
    func previewRevolut(_ statement: RevolutStatement, now: Date = .now, calendar: Calendar = .current) -> RevolutImport {
        var copy = self
        return copy.importRevolut(statement, now: now, calendar: calendar)
    }

    /// Adds what is new in the statement. A holding with a sale of more than it holds gets nothing.
    @discardableResult
    mutating func importRevolut(_ statement: RevolutStatement, now: Date = .now, calendar: Calendar = .current) -> RevolutImport {
        var result = RevolutImport()
        let rows = readRevolut(statement, into: &result)
        // Counted, so that two equal rows of one file are both kept.
        var known: [String: Int] = [:]
        for r in investments.records.values {
            let sources = (r.purchases + r.sales).compactMap(\.source)
                + (r.dividends + r.fees).compactMap(\.source) + r.splits.compactMap(\.source)
            for s in sources { known[s, default: 0] += 1 }
        }
        var fresh: [RevolutRow] = []
        for row in rows {
            if let left = known[row.source], left > 0 {
                known[row.source] = left - 1
                result.duplicates += 1
            } else {
                fresh.append(row)
            }
        }
        fresh.sort { ($0.day.number, $0.order, $0.time, $0.line) < ($1.day.number, $1.order, $1.time, $1.line) }

        // Rows of one holding go together.
        var groups: [String: [RevolutRow]] = [:]
        for row in fresh { groups[row.ticker.folded, default: []].append(row) }
        for key in groups.keys.sorted() {
            addRevolut(groups[key]!, key: key, into: &result, now: now, calendar: calendar)
        }
        result.items.sort { ($0.day.number, $0.line) < ($1.day.number, $1.line) }
        result.problems.sort { $0.line < $1.line }
        return result
    }

    private func readRevolut(_ s: RevolutStatement, into result: inout RevolutImport) -> [RevolutRow] {
        let book = investments
        var out: [RevolutRow] = []
        for (r, line) in zip(s.rows, s.lines) {
            func cell(_ i: Int?) -> String {
                i.flatMap { $0 < r.count ? r[$0].trimmingCharacters(in: .whitespaces) : nil } ?? ""
            }
            let echo = r.map(\.hidingLongNumbers).joined(separator: "; ")
            func report(_ reason: RevolutImport.Problem.Reason) {
                result.problems.append(.init(line: line, reason: reason, text: echo))
            }
            guard r.count >= 2 else { report(.notATableRow); continue }
            guard s.ready else { report(.columnsNotChosen); continue }
            let written = cell(s.typeCol)
            let type = written.folded.filter(\.isLetter)
            let kind: RevolutImport.Kind
            if type.isEmpty { report(.noType); continue }
            else if type.hasPrefix("CASH"), type.contains("TOPUP") || type.contains("WITHDRAWAL") { result.ignored += 1; continue }
            else if type == "STOCKSPLIT" { kind = .split }
            else if type.hasPrefix("BUY") { kind = .purchase }
            else if type.hasPrefix("SELL") { kind = .sale }
            else if type == "DIVIDEND" { kind = .dividend }
            else if type.hasSuffix("FEE") { kind = .fee }
            else { result.unknownKinds[written.hidingLongNumbers, default: 0] += 1; continue }

            guard let day = revolutDay(cell(s.dateCol)) else { report(.noDate); continue }
            let ticker = cell(s.tickerCol)
            guard !ticker.isEmpty else { report(.noTicker); continue }
            let currency = cell(s.currencyCol).uppercased()
            guard currency.count == 3, currency.allSatisfy(\.isLetter) else { report(.noCurrency); continue }

            var units: Decimal = 0
            if kind == .purchase || kind == .sale || kind == .split {
                guard let q = revolutNumber(cell(s.quantityCol), currency: currency) else { report(.noQuantity); continue }
                units = kind == .split ? q : abs(q)
                guard units != 0 else { report(.notPositive); continue }
            }
            var total = 0, euros = 0
            if kind != .split {
                guard var amount = revolutNumber(cell(s.totalCol), currency: currency) else { report(.noAmount); continue }
                // A dividend taken back cannot be recorded as one received.
                if kind != .dividend { amount = abs(amount) }
                total = Exact.cents(amount * 100)
                let fx = cell(s.rateCol)
                if currency == "EUR" {
                    euros = total
                } else if !fx.isEmpty {
                    guard let rate = revolutNumber(fx, currency: currency), rate > 0 else { report(.unreadableRate); continue }
                    euros = Exact.cents(amount * 100 / rate)
                } else if let kept = book.rate(currency, on: day), day.number - kept.day.number <= 7 {
                    euros = Exact.cents(amount * 100 / kept.rate)
                } else {
                    report(.noRate); continue
                }
                guard euros > 0 || (kind == .purchase && amount == 0) else { report(.notPositive); continue }
            }
            let source = [s.dateCol, s.tickerCol, s.typeCol, s.quantityCol, s.priceCol, s.totalCol, s.currencyCol, s.rateCol]
                .map { cell($0) }.joined(separator: "\u{1F}")
            out.append(RevolutRow(line: line, day: day, time: cell(s.dateCol), kind: kind, ticker: ticker, currency: currency,
                                  totalCents: total, euroCents: euros, units: units, source: source, echo: echo))
        }
        return out
    }

    /// The holdings the ticker names, by the code of their symbol or by their name.
    private func revolutHoldings(_ key: String, currency: String) -> [Holding] {
        let found = holdings.filter { h in
            let code = holdingRecord(h).symbol?.split(separator: ".").first.map { String($0).folded }
            return code == key || h.name.folded == key
        }
        let same = found.filter { (holdingRecord($0).currency ?? "EUR") == currency }
        return found.count > 1 && !same.isEmpty ? same : found
    }

    private mutating func addRevolut(_ rows: [RevolutRow], key: String, into result: inout RevolutImport,
                                     now: Date, calendar: Calendar) {
        func report(_ row: RevolutRow, _ reason: RevolutImport.Problem.Reason) {
            result.problems.append(.init(line: row.line, reason: reason, text: row.echo))
        }
        guard let first = rows.first else { return }
        let found = revolutHoldings(key, currency: first.currency)
        guard found.count <= 1 else { rows.forEach { report($0, .severalHoldings) }; return }

        // On a copy, so that a holding that cannot be added whole is left as it was.
        var trial = self
        var id = found.first?.id
        var items: [RevolutImport.Item] = []
        var refused: [(RevolutRow, RevolutImport.Problem.Reason)] = []
        for row in rows {
            let held = id.flatMap { id in trial.holdings.first { $0.id == id } }.map { trial.holdingRecord($0) }
            var ratio: Decimal?
            if row.kind == .split {
                let before = held.map { Ledger($0).state(on: row.day.adding(-1)).units } ?? 0
                if held?.splits.contains(where: { abs($0.day.number - row.day.number) <= 7 }) == true {
                    refused.append((row, .splitAlreadyThere)); continue
                }
                guard before > 0, before + row.units > 0 else { refused.append((row, .nothingToSplit)); continue }
                ratio = (before + row.units) / before
            }
            if id == nil {
                id = trial.addHolding(name: row.ticker, currency: row.currency == "EUR" ? nil : row.currency, now: now)
            }
            guard let id, let holding = trial.holdings.first(where: { $0.id == id }) else {
                refused.append((row, .notSaved)); continue
            }
            // The total is in the row's currency; a holding in another one has it worked out from the euros.
            let total = (trial.holdingRecord(holding).currency ?? "EUR") == row.currency ? row.totalCents : nil
            var entry: UUID?
            var added = false
            switch row.kind {
            case .purchase:
                entry = trial.addPurchase(id, day: row.day, euroCents: row.euroCents, units: row.units, totalCents: total,
                                          now: now, calendar: calendar)
                added = entry != nil
            case .sale:
                entry = trial.addSale(id, day: row.day, euroCents: row.euroCents, units: row.units, totalCents: total,
                                      now: now, calendar: calendar)
                added = entry != nil
            case .dividend:
                entry = trial.addDividend(id, day: row.day, euroCents: row.euroCents, now: now, calendar: calendar)
                added = entry != nil
            case .fee:
                entry = trial.addInvestmentFee(id, day: row.day, euroCents: row.euroCents, now: now, calendar: calendar)
                added = entry != nil
            case .split:
                added = trial.addSplit(id, day: row.day, ratio: ratio ?? 0, now: now, calendar: calendar)
            }
            // A sale, or a reverse split, that leaves less than was sold.
            guard added, trial.markImported(id, entry: entry, splitDay: row.day, source: row.source) else {
                let reason: RevolutImport.Problem.Reason = row.kind == .sale || row.kind == .split ? .soldMoreThanHeld : .notSaved
                rows.forEach { report($0, reason) }
                return
            }
            items.append(.init(line: row.line, day: row.day, kind: row.kind, ticker: row.ticker, currency: row.currency,
                               euroCents: row.euroCents,
                               units: row.kind == .dividend || row.kind == .fee ? nil : row.units,
                               ratio: ratio, newHolding: found.isEmpty))
        }
        refused.forEach { report($0.0, $0.1) }
        guard !items.isEmpty else { return }
        self = trial
        result.items += items
        if found.isEmpty { result.newHoldings += 1 }
    }

    /// Notes the row on the entry just added, or with no entry on the split of that day.
    private mutating func markImported(_ id: UUID, entry: UUID?, splitDay: CalendarDay, source: String) -> Bool {
        editBook { book in
            guard var r = book.record(id) else { return false }
            if let entry {
                if let i = r.purchases.firstIndex(where: { $0.id == entry }) { r.purchases[i].source = source }
                else if let i = r.sales.firstIndex(where: { $0.id == entry }) { r.sales[i].source = source }
                else if let i = r.dividends.firstIndex(where: { $0.id == entry }) { r.dividends[i].source = source }
                else if let i = r.fees.firstIndex(where: { $0.id == entry }) { r.fees[i].source = source }
                else { return false }
            } else {
                guard let i = r.splits.firstIndex(where: { $0.day == splitDay }) else { return false }
                r.splits[i].source = source
            }
            book.records[id.uuidString] = r
            return true
        }
    }
}
