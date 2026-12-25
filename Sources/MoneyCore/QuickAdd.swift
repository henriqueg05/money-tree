import Foundation

/// One line typed by hand, such as "4,50 cafe" or "ontem 12 almoco dinheiro".
public struct QuickEntry: Equatable {
    /// Negative for money out.
    public let cents: Int
    public let date: Date
    public let accountID: UUID
    public let text: String

    /// Nil when there is no account, no amount other than zero, or nothing left to describe it.
    public static func parse(_ raw: String, accounts: [Account], now: Date, calendar: Calendar) -> QuickEntry? {
        guard let first = accounts.first else { return nil }
        var words = raw.split(whereSeparator: \.isWhitespace).map(String.init)

        let days = ["HOJE": 0, "TODAY": 0, "ONTEM": 1, "YESTERDAY": 1, "ANTEONTEM": 2]
        var back = 0
        if let i = words.firstIndex(where: { days[$0.folded] != nil }) {
            back = days[words[i].folded]!
            words.remove(at: i)
        }

        let account = takeAccount(&words, accounts) ?? first

        func isEuro(_ i: Int) -> Bool { words.indices.contains(i) && ["€", "EUR"].contains(words[i].folded) }
        let amounts = words.indices.compactMap { i in Money.parse(words[i]).map { (index: i, cents: $0) } }
        // A number that looks like money, with decimals or a euro sign, before any other.
        let marked = amounts.first { a in
            let w = words[a.index]
            return w.contains("€") || w.folded.contains("EUR") || w.range(of: "[.,][0-9]", options: .regularExpression) != nil
                || isEuro(a.index - 1) || isEuro(a.index + 1)
        }
        guard let amount = marked ?? amounts.first, amount.cents != 0 else { return nil }
        let moneyIn = words[amount.index].drop { $0 == "€" }.hasPrefix("+") || words.first == "+"
        if words.first == "+" { words[0] = "" }
        words[amount.index] = ""
        let text = words.filter { !$0.isEmpty && !["€", "EUR"].contains($0.folded) }.joined(separator: " ")
        guard !text.isEmpty, let date = calendar.date(byAdding: .day, value: -back, to: now) else { return nil }
        return QuickEntry(cents: moneyIn ? abs(amount.cents) : -abs(amount.cents), date: date, accountID: account.id, text: text)
    }

    /// The account the words name, taken out of them: by its name, or the cash one for "dinheiro" or "cash".
    private static func takeAccount(_ words: inout [String], _ accounts: [Account]) -> Account? {
        let keys = words.map(\.folded)
        // The longest name first, so that "Conta Poupanca" is not taken for "Conta".
        let names = accounts.map { (account: $0, words: $0.name.folded.split(separator: " ").map(String.init)) }
            .sorted { $0.words.count > $1.words.count }
        for name in names where !name.words.isEmpty && name.words.count <= keys.count {
            for i in 0...(keys.count - name.words.count) where Array(keys[i..<i + name.words.count]) == name.words {
                words.removeSubrange(i..<i + name.words.count)
                return name.account
            }
        }
        guard let i = keys.firstIndex(where: { $0 == "DINHEIRO" || $0 == "CASH" }),
              let cash = accounts.first(where: { $0.kind == .cash }) else { return nil }
        words.remove(at: i)
        return cash
    }
}
